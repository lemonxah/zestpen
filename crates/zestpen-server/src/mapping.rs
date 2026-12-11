use anyhow::{bail, Context, Result};
use dt_capture::MonitorInfo;
use dt_input::VirtualTablet;
use serde_json::Value;
use std::{path::Path, path::PathBuf, time::Duration};
use tokio::{
    io::{AsyncBufReadExt, BufReader},
    net::UnixStream,
    task::JoinHandle,
};
use tracing::{info, warn};

pub struct Mapping {
    pub output: String,
    watcher: Option<JoinHandle<()>>,
}

impl Drop for Mapping {
    fn drop(&mut self) {
        if let Some(watcher) = &self.watcher {
            watcher.abort();
        }
    }
}

async fn command(program: &str, args: &[&str]) -> Result<Vec<u8>> {
    let output = tokio::time::timeout(
        Duration::from_secs(3),
        tokio::process::Command::new(program)
            .args(args)
            .kill_on_drop(true)
            .output(),
    )
    .await
    .context("Desktop command timed out")??;
    if !output.status.success() {
        bail!(
            "{program}: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        );
    }
    Ok(output.stdout)
}

fn select_output(
    outputs: &[Value],
    monitor: &MonitorInfo,
    override_name: Option<&str>,
) -> Result<String> {
    let enabled: Vec<_> = outputs
        .iter()
        .filter(|o| o["enabled"] == true && o["connected"] == true)
        .collect();
    let name = override_name.or_else(|| {
        monitor
            .mapping_id
            .as_deref()
            .filter(|id| enabled.iter().any(|o| o["name"].as_str() == Some(*id)))
    });
    let matches: Vec<_> = enabled
        .into_iter()
        .filter(|o| {
            if let Some(name) = name {
                return o["name"].as_str() == Some(name);
            }
            monitor.position.is_some_and(|(x, y)| {
                o["pos"]["x"].as_i64() == Some(x as i64) && o["pos"]["y"].as_i64() == Some(y as i64)
            })
        })
        .collect();
    if matches.len() != 1 {
        bail!("Cannot uniquely identify the selected display; enter its connector name in Input monitor");
    }
    Ok(matches[0]["name"]
        .as_str()
        .context("Output has no name")?
        .to_owned())
}

async fn set_property(event: &str, property: &str, signature: &str, value: &str) -> Result<()> {
    let path = format!("/org/kde/KWin/InputDevice/{event}");
    command(
        "busctl",
        &[
            "--user",
            "set-property",
            "org.kde.KWin",
            &path,
            "org.kde.KWin.InputDevice",
            property,
            signature,
            value,
        ],
    )
    .await?;
    Ok(())
}

fn event_node(path: &Path) -> Option<String> {
    std::fs::read_dir(path)
        .ok()?
        .filter_map(Result::ok)
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .find(|name| name.starts_with("event"))
}

fn desktop_is(desktops: &str, name: &str) -> bool {
    desktops.split(':').any(|s| s.eq_ignore_ascii_case(name))
}

fn select_hyprland_output(
    monitors: &[Value],
    monitor: &MonitorInfo,
    override_name: Option<&str>,
) -> Result<String> {
    let names: Vec<_> = monitors
        .iter()
        .filter(|m| m["disabled"] != true)
        .filter_map(|m| m["name"].as_str())
        .collect();
    let wanted = override_name.or(monitor.mapping_id.as_deref());
    match (wanted, names.as_slice()) {
        (Some(name), _) if names.contains(&name) => Ok(name.to_owned()),
        (None, [only]) => Ok((*only).to_owned()),
        _ => {
            bail!("Cannot identify the selected display; enter its connector name in Input monitor")
        }
    }
}

fn hyprland_name(name: &str) -> String {
    name.to_lowercase().replace(' ', "-")
}

fn matching_devices(devices: &Value, kind: &str, base: &str) -> Vec<String> {
    devices[kind]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|d| d["name"].as_str())
        .filter(|name| {
            name.strip_prefix(base).is_some_and(|rest| {
                rest.is_empty()
                    || rest
                        .strip_prefix('-')
                        .is_some_and(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
            })
        })
        .map(str::to_owned)
        .collect()
}

async fn hyprctl(args: &[&str]) -> Result<()> {
    let reply = command("hyprctl", args).await?;
    let reply = String::from_utf8_lossy(&reply);
    let reply = reply.trim();
    if reply != "ok" {
        bail!("hyprctl: {reply}");
    }
    Ok(())
}

async fn bind_hyprland_device(device: &str, output: &str) -> Result<()> {
    let lua = format!(
        "hl.device({{ name = {}, output = {} }})",
        Value::from(device),
        Value::from(output)
    );
    let Err(error) = hyprctl(&["eval", &lua]).await else {
        return Ok(());
    };
    hyprctl(&["keyword", &format!("device[{device}]:output"), output])
        .await
        .map_err(|_| error)
}

async fn bind_hyprland_devices(devices: &[String], output: &str) -> Result<()> {
    for device in devices {
        bind_hyprland_device(device, output).await?;
    }
    Ok(())
}

fn hyprland_event_socket() -> Result<PathBuf> {
    let runtime = std::env::var_os("XDG_RUNTIME_DIR").context("XDG_RUNTIME_DIR is not set")?;
    let instance = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")
        .context("HYPRLAND_INSTANCE_SIGNATURE is not set")?;
    Ok(PathBuf::from(runtime)
        .join("hypr")
        .join(instance)
        .join(".socket2.sock"))
}

async fn keep_hyprland_mapping(
    events: UnixStream,
    devices: Vec<String>,
    output: String,
) -> Result<()> {
    let mut lines = BufReader::new(events).split(b'\n');
    while let Some(line) = lines.next_segment().await? {
        if line.starts_with(b"configreloaded>>") {
            match bind_hyprland_devices(&devices, &output).await {
                Ok(()) => info!("Restored display mapping to {output} after config reload"),
                Err(e) => warn!("Could not restore display mapping: {e}"),
            }
        }
    }
    Ok(())
}

async fn map_hyprland(
    monitor: &MonitorInfo,
    tablet_name: &str,
    override_name: Option<&str>,
) -> Result<Mapping> {
    let monitors: Value = serde_json::from_slice(&command("hyprctl", &["-j", "monitors"]).await?)?;
    let output = select_hyprland_output(
        monitors.as_array().context("Missing monitors")?,
        monitor,
        override_name,
    )?;
    let expected = [
        ("pen", "tablets", hyprland_name(tablet_name)),
        ("touch", "touch", hyprland_name(dt_input::TOUCH_DEVICE_NAME)),
    ];
    let mut names = Vec::new();
    for (label, kind, base) in &expected {
        let mut found = Vec::new();
        for _ in 0..30 {
            let devices: Value =
                serde_json::from_slice(&command("hyprctl", &["-j", "devices"]).await?)?;
            found = matching_devices(&devices, kind, base);
            if !found.is_empty() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        if found.is_empty() {
            bail!("Could not map {label}: Device not registered");
        }
        names.extend(found);
    }
    let events = match hyprland_event_socket() {
        Ok(path) => UnixStream::connect(path).await.map_err(Into::into),
        Err(e) => Err(e),
    };
    bind_hyprland_devices(&names, &output).await?;
    let watcher = match events {
        Ok(events) => {
            let output = output.clone();
            Some(tokio::spawn(async move {
                if let Err(e) = keep_hyprland_mapping(events, names, output).await {
                    warn!("Stopped watching for Hyprland config reloads: {e}");
                }
            }))
        }
        Err(e) => {
            warn!("Display mapping will be lost if Hyprland reloads its config: {e}");
            None
        }
    };
    Ok(Mapping { output, watcher })
}

pub async fn map_tablet(
    monitor: &MonitorInfo,
    tablet: &mut VirtualTablet,
    tablet_name: &str,
    override_name: Option<&str>,
) -> Result<Mapping> {
    let desktops = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default();
    if desktop_is(&desktops, "hyprland") {
        return map_hyprland(monitor, tablet_name, override_name).await;
    }
    if !desktop_is(&desktops, "kde") {
        bail!("Automatic mapping is currently supported on KDE and Hyprland; map Drawing Tablet Pen and Drawing Tablet Touch in desktop settings");
    }
    let bytes = command("kscreen-doctor", &["-j"])
        .await
        .context("kscreen-doctor is required for automatic mapping")?;
    let data: Value = serde_json::from_slice(&bytes)?;
    let output = select_output(
        data["outputs"].as_array().context("Missing outputs")?,
        monitor,
        override_name,
    )?;
    let paths = tablet.device_syspaths()?;
    for (index, path) in paths.iter().enumerate() {
        // udev and KWin discover a new uinput device asynchronously.
        let mut last_error = None;
        let mut mapped = false;
        for _ in 0..30 {
            if let Some(event) = event_node(path) {
                let result = async {
                    if index == 0 {
                        set_property(&event, "mapToWorkspace", "b", "false").await?;
                        set_property(&event, "tabletToolIsRelative", "b", "false").await?;
                    }
                    set_property(&event, "outputName", "s", &output).await
                }
                .await;
                match result {
                    Ok(()) => {
                        mapped = true;
                        break;
                    }
                    Err(e) => last_error = Some(e),
                }
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        if !mapped {
            bail!(
                "Could not map {}: {}",
                if index == 0 { "pen" } else { "touch" },
                last_error
                    .map(|e| e.to_string())
                    .unwrap_or_else(|| "Device not registered".into())
            );
        }
    }
    Ok(Mapping {
        output,
        watcher: None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    fn monitor(position: Option<(i32, i32)>, mapping_id: Option<&str>) -> MonitorInfo {
        MonitorInfo {
            node_id: 1,
            width: 1920,
            height: 1080,
            position,
            mapping_id: mapping_id.map(str::to_owned),
            restore_token: None,
            _session: std::sync::Arc::new(()),
        }
    }
    fn outputs() -> Vec<Value> {
        vec![
            json!({"name":"DP-1","enabled":true,"connected":true,"pos":{"x":-1920,"y":0}}),
            json!({"name":"DP-2","enabled":true,"connected":true,"pos":{"x":0,"y":0}}),
        ]
    }
    #[test]
    fn selects_origin_instead_of_identical_resolution() {
        assert_eq!(
            select_output(&outputs(), &monitor(Some((-1920, 0)), None), None).unwrap(),
            "DP-1"
        );
    }
    #[test]
    fn missing_or_ambiguous_metadata_requires_explicit_choice() {
        assert!(select_output(&outputs(), &monitor(None, None), None).is_err());
        let mut duplicate = outputs();
        duplicate[1]["pos"]["x"] = json!(-1920);
        assert!(select_output(&duplicate, &monitor(Some((-1920, 0)), None), None).is_err());
        assert_eq!(
            select_output(&duplicate, &monitor(Some((-1920, 0)), Some("DP-2")), None).unwrap(),
            "DP-2"
        );
    }
    #[test]
    fn manual_override_is_validated() {
        assert_eq!(
            select_output(&outputs(), &monitor(None, None), Some("DP-2")).unwrap(),
            "DP-2"
        );
        assert!(select_output(&outputs(), &monitor(None, None), Some("DP-9")).is_err());
        let mut disabled = outputs();
        disabled[1]["enabled"] = json!(false);
        assert!(select_output(&disabled, &monitor(None, None), Some("DP-2")).is_err());
    }
    #[test]
    fn hyprland_uses_connector_and_ignores_bogus_origin() {
        let monitors = vec![
            json!({"name":"DP-1","x":4480,"y":0,"disabled":false}),
            json!({"name":"DP-2","x":0,"y":0,"disabled":false}),
            json!({"name":"DP-3","x":1920,"y":0,"disabled":true}),
        ];
        let select = |mapping_id, name| {
            select_hyprland_output(&monitors, &monitor(Some((0, 0)), mapping_id), name)
        };
        assert_eq!(select(Some("DP-1"), None).unwrap(), "DP-1");
        assert_eq!(select(Some("DP-1"), Some("DP-2")).unwrap(), "DP-2");
        assert!(select(None, None).is_err());
        assert!(select(Some("DP-3"), None).is_err());
        assert!(select(Some("DP-1"), Some("DP-9")).is_err());
        assert_eq!(
            select_hyprland_output(&monitors[..1], &monitor(Some((0, 0)), None), None).unwrap(),
            "DP-1"
        );
    }
    #[test]
    fn hyprland_devices_match_by_name_and_duplicate_suffix() {
        let devices = json!({"tablets":[
            {"name":"drawing-tablet-pen"},
            {"name":"drawing-tablet-pen-1"},
            {"name":"drawing-tablet-pencil"},
            {"name":"drawing-tablet-pen-pad"},
            {"type":"tabletTool"}
        ]});
        assert_eq!(
            matching_devices(&devices, "tablets", &hyprland_name("Drawing Tablet Pen")),
            ["drawing-tablet-pen", "drawing-tablet-pen-1"]
        );
        assert!(matching_devices(&devices, "touch", "drawing-tablet-touch").is_empty());
    }
    #[test]
    fn desktop_list_is_matched_by_entry() {
        assert!(desktop_is("Hyprland", "hyprland"));
        assert!(desktop_is("ubuntu:KDE", "kde"));
        assert!(!desktop_is("GNOME", "kde"));
    }
}
