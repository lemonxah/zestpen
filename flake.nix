{
  description = "ZestPen - Turn your Android device into a professional graphics tablet for Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    let
      # ── Overlay ────────────────────────────────────────────────────────
      # Consumers can apply this overlay to their own nixpkgs instance:
      #   nixpkgs.overlays = [ zestpen.overlays.default ];
      #   environment.systemPackages = [ pkgs.zestpen ];
      overlay = final: prev:
        let
          gstPlugins = with final.gst_all_1; [
            gstreamer
            gst-plugins-base
            gst-plugins-good
            gst-plugins-bad
            gst-vaapi
          ];

          runtimeLibs = with final; [
            wayland
            libxkbcommon
            libGL
            vulkan-loader
          ];
        in {
          drawing-tablet = final.zestpen;
          zestpen = final.rustPlatform.buildRustPackage {
            pname = "zestpen";
            version = "1.1.1";

            src = final.lib.cleanSource ./.;

            cargoLock.lockFile = ./Cargo.lock;

            # --- build inputs -------------------------------------------------
            nativeBuildInputs = with final; [
              pkg-config
              clang
              rustPlatform.bindgenHook
              makeWrapper
            ];

            buildInputs = with final; [
              # PipeWire
              pipewire

              # GStreamer (dev headers)
              gst_all_1.gstreamer
              gst_all_1.gst-plugins-base

              # GLib / system
              glib

              # eframe / egui (Wayland + GPU)
              wayland
              libxkbcommon
              libGL
              vulkan-loader
              libx11
              libxcursor
              libxrandr
              libxi
            ];

            # Only build the server binary
            cargoBuildFlags = [ "--bin" "zestpen-server" ];
            cargoTestFlags  = [ "--bin" "zestpen-server" ];

            # --- install phase ------------------------------------------------
            postInstall = ''
              ln -s zestpen-server $out/bin/drawing-tablet

              # Desktop file
              install -Dm644 pkg/60-zestpen.rules $out/lib/udev/rules.d/60-zestpen.rules
              install -Dm644 pkg/zestpen.desktop \
                $out/share/applications/zestpen.desktop

              # Icon
              install -Dm644 crates/zestpen-server/assets/icon.png \
                $out/share/icons/hicolor/256x256/apps/zestpen.png

              # License & docs
              install -Dm644 LICENSE $out/share/licenses/zestpen/LICENSE
              install -Dm644 README.md $out/share/doc/zestpen/README.md

              # Wrap the binary so it can find GStreamer plugins and Wayland/GL libs
              wrapProgram $out/bin/zestpen-server \
                --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${final.lib.makeSearchPath "lib/gstreamer-1.0" gstPlugins}" \
                --prefix LD_LIBRARY_PATH : "${final.lib.makeLibraryPath runtimeLibs}"
            '';

            meta = with final.lib; {
              description = "Stream your desktop to an Android tablet and use it as a drawing tablet";
              homepage = "https://github.com/lemonxah/zestpen";
              license = licenses.mit;
              platforms = platforms.linux;
              mainProgram = "zestpen-server";
            };
          };
        };

    in
    {
      # Overlay for consumers to apply to their own nixpkgs
      overlays.default = overlay;

    } // flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs {
          inherit system;
          overlays = [ overlay ];
        };

        gstPlugins = with pkgs.gst_all_1; [
          gstreamer
          gst-plugins-base
          gst-plugins-good
          gst-plugins-bad
          gst-vaapi
        ];

        runtimeLibs = with pkgs; [
          wayland
          libxkbcommon
          libGL
          vulkan-loader
        ];
      in {
        packages = {
          zestpen = pkgs.zestpen;
          drawing-tablet = pkgs.zestpen;
          default = pkgs.zestpen;
        };

        devShells.default = pkgs.mkShell {
          inputsFrom = [ pkgs.zestpen ];

          packages = with pkgs; [
            just
            cargo-watch
            rust-analyzer
          ];

          # Ensure GStreamer plugins and GL/Wayland libs are available during dev
          shellHook = ''
            export GST_PLUGIN_SYSTEM_PATH_1_0="${pkgs.lib.makeSearchPath "lib/gstreamer-1.0" gstPlugins}"
            export LD_LIBRARY_PATH="${pkgs.lib.makeLibraryPath runtimeLibs}:$LD_LIBRARY_PATH"
          '';
        };

        # ── Android (placeholder) ────────────────────────────────────────
        # TODO: Add android build outputs here.
        # Potential approaches:
        #   • pkgs.androidenv.composeAndroidPackages + Gradle wrapper
        #   • A passthru script that invokes `./gradlew assembleRelease`
      }
    );
}
