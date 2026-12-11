# ZestPen Project Commands

# Default recipe - show available commands
default:
    @just --list

# === Rust Server ===

# Build the server (debug)
build:
    cargo build

# Build the server (release)
build-release:
    cargo build --release

# Run all tests
test:
    cargo test

# Run the server (debug)
run:
    cargo run --bin zestpen-server

# Run the server (release)
run-release:
    cargo run --release --bin zestpen-server

# Run the server with custom options
run-with port="9999" fps="60" bitrate="8000":
    cargo run --bin zestpen-server -- --port {{port}} --fps {{fps}} --bitrate {{bitrate}}

# Check code without building
check:
    cargo check

# Format code
fmt:
    cargo fmt

# Run clippy lints
clippy:
    cargo clippy -- -W clippy::all

# Clean build artifacts
clean:
    cargo clean

# === Android App ===

# Build Android app (debug)
android-build:
    cd android && ./gradlew assembleDebug

# Build Android app (release)
android-build-release:
    cd android && ./gradlew assembleRelease

android-build-release-bundle:
    cd android && ./gradlew bundleRelease

# Install Android app via ADB (debug)
android-install: android-build android-adb-install

# Install APK directly via ADB
android-adb-install:
    #!/usr/bin/env bash
    set -euo pipefail
    installed=0
    for serial in $(adb devices | awk 'NR > 1 && $2 == "device" { print $1 }'); do
        features=$(adb -s "$serial" shell pm list features </dev/null)
        if [[ $features == *oculus.hardware.* || $features == *android.hardware.vr.headtracking* ]]; then
            echo "Skipping VR headset $serial"
            continue
        fi
        echo "Installing on $serial"
        adb -s "$serial" install -r android/app/build/outputs/apk/debug/app-debug.apk
        installed=$((installed + 1))
    done
    if [[ $installed -eq 0 ]]; then
        echo "No tablet or phone connected." >&2
        exit 1
    fi

# Uninstall Android app
android-uninstall:
    adb uninstall com.drawingtablet

# Build and install Android app
android-deploy: android-build android-adb-install

# Clean Android build
android-clean:
    cd android && ./gradlew clean

# View Android logs
android-logs:
    adb logcat -s "DrawingTablet:*" "UdpClient:*" "VideoDecoder:*" "InputCapture:*"

# === Development ===

# Watch for changes and rebuild
watch:
    cargo watch -x check

# Run server with debug logging
run-debug:
    RUST_LOG=debug cargo run --bin zestpen-server

# Run server with trace logging
run-trace:
    RUST_LOG=trace cargo run --bin zestpen-server

# === Testing ===

# Test virtual tablet with evtest (requires sudo)
test-tablet:
    @echo "Creating virtual tablet - check with: sudo evtest"
    @echo "Press Ctrl+C to stop"
    cargo run --example test_tablet 2>/dev/null || echo "Note: Create examples/test_tablet.rs to test"

# Verify GStreamer VA-API is available
check-vaapi:
    gst-inspect-1.0 vaapih264enc || echo "VA-API encoder not found, will use x264 fallback"

# Check PipeWire is running
check-pipewire:
    pw-cli info 0 || echo "PipeWire not running"

# === Full Workflow ===

# Build everything
all: build android-build

# Clean everything
clean-all: clean android-clean

# Full release build
release-build: build-release android-build-release

[doc('Build and install the server on this computer (asks for sudo)')]
install:
    cargo build --release --locked --bin zestpen-server
    sudo install -Dm755 target/release/zestpen-server /usr/local/bin/zestpen-server
    sudo install -Dm644 pkg/zestpen.desktop /usr/local/share/applications/zestpen.desktop
    sudo install -Dm644 crates/zestpen-server/assets/icon.png /usr/local/share/icons/hicolor/256x256/apps/zestpen.png
    sudo install -Dm644 pkg/60-zestpen.rules /etc/udev/rules.d/60-zestpen.rules
    -sudo modprobe uinput
    -sudo udevadm control --reload
    -sudo udevadm trigger --action=change --sysname-match=uinput
    -sudo gtk-update-icon-cache -qtf /usr/local/share/icons/hicolor
    -kbuildsycoca6 --noincremental >/dev/null 2>&1
    @echo "Installed. Start it with zestpen-server or from your app menu."

# === Releases ===

[doc('Show the current version')]
version:
    @sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -1

[doc('Set the version everywhere: just bump 1.2.0')]
bump new_version:
    sed -i '0,/^version = ".*"/s//version = "{{new_version}}"/' Cargo.toml
    cargo update --workspace
    sed -i 's/^pkgver=.*/pkgver={{new_version}}/' PKGBUILD
    sed -i 's/^\( *version = "\)[^"]*";/\1{{new_version}}";/' flake.nix
    sed -i 's/^Version:.*/Version:        {{new_version}}/' pkg/rpm/zestpen.spec
    @app=$(sed -n 's/.*versionName = "\(.*\)".*/\1/p' android/app/build.gradle.kts); \
    if [ "$app" = "{{new_version}}" ]; then \
        echo "Android app is already at {{new_version}}"; \
    elif git diff --quiet "v$app" -- android ':!android/gradle/gradle-daemon-jvm.properties' 2>/dev/null; then \
        echo "Android app has not changed since $app; the release will reuse that APK"; \
    else \
        perl -pi -e 's/(versionCode = )(\d+)/$1 . ($2 + 1)/e; s/versionName = "[^"]*"/versionName = "{{new_version}}"/' android/app/build.gradle.kts; \
    fi
    @echo "Bumped to {{new_version}}"

[doc('Test, bump, commit, tag, push, then publish to GitHub, the PPA and the AUR. Optional message: just release 1.2.0 "fix pressure"')]
release new_version msg="":
    @test "$(git branch --show-current)" = main || { echo "Switch to main first."; exit 1; }
    @git diff --quiet HEAD || { echo "There are uncommitted changes. Commit them first: the tests run on the files on disk, but the release is made from what is committed."; exit 1; }
    @test -z "$(git ls-files --others --exclude-standard)" || { echo "There are untracked files. Commit or remove them first."; exit 1; }
    pkg/deb/release-ppa.sh --dry-run >/dev/null
    pkg/aur/release-aur.sh --dry-run
    cargo test --locked
    just bump {{new_version}}
    git add Cargo.toml Cargo.lock PKGBUILD flake.nix pkg/rpm/zestpen.spec android/app/build.gradle.kts
    if git diff --cached --quiet; then \
        echo "Version bump already committed; continuing release"; \
    else \
        git commit -m "v{{new_version}}{{ if msg != "" { ": " + msg } else { "" } }}"; \
    fi
    git tag -a "v{{new_version}}" -m "v{{new_version}}{{ if msg != "" { ": " + msg } else { "" } }}"
    git push origin main "v{{new_version}}"
    gh release create "v{{new_version}}" --repo lemonxah/zestpen --title "ZestPen {{new_version}}" --generate-notes
    just ppa
    just aur

[doc('Build, sign and upload this version to the Ubuntu PPA. Options go to pkg/deb/release-ppa.sh: just ppa --rev 2')]
ppa *options:
    pkg/deb/release-ppa.sh {{options}}

[doc('Publish this version to the AUR. Options go to pkg/aur/release-aur.sh: just aur --rel 2')]
aur *options:
    pkg/aur/release-aur.sh {{options}}

[doc('Build a .deb inside a container: pkg/deb/zestpen_<version>-<image>_amd64.deb')]
deb image="ubuntu:24.04":
    pkg/deb/build-deb.sh --container {{image}}

[doc('Build an .rpm inside a Fedora container: pkg/rpm/rpmbuild/RPMS/')]
rpm image="fedora:latest":
    pkg/rpm/build-rpm.sh --container {{image}}

[doc('Build an AppImage inside an Ubuntu 24.04 container: target/appimage/zestpen-<version>-x86_64.AppImage')]
appimage:
    pkg/appimage/build-appimage.sh
