#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$PROJECT_DIR"

usage() {
    cat <<'EOT'
Build target/appimage/zestpen-<version>-x86_64.AppImage inside an Ubuntu
24.04 container (podman or docker). The AppImage runs on distros with glibc
2.39 or newer. It brings its own GStreamer and video encoders and uses the
host's PipeWire, Avahi and graphics drivers.

Usage:
  pkg/appimage/build-appimage.sh [--image IMAGE]

  --image IMAGE  Base image (default ubuntu:24.04).
EOT
}

if [ "${ZESTPEN_APPIMAGE_INNER:-}" != 1 ]; then
    IMAGE="ubuntu:24.04"
    while [ $# -gt 0 ]; do
        case "$1" in
            --image)   IMAGE="$2"; shift 2 ;;
            -h|--help) usage; exit 0 ;;
            *)         echo "unknown option $1" >&2; exit 1 ;;
        esac
    done
    ENGINE=$(command -v podman || command -v docker || true)
    [ -n "$ENGINE" ] || { echo "podman or docker is required" >&2; exit 1; }
    SLUG="${IMAGE//[:\/]/-}"
    TAG="zestpen-appimage-build:$SLUG"
    "$ENGINE" build --build-arg "BASE=$IMAGE" -t "$TAG" -f "$SCRIPT_DIR/Containerfile" "$SCRIPT_DIR"
    USER_ARGS=()
    [[ "$ENGINE" == *docker ]] && USER_ARGS=(--user "$(id -u):$(id -g)" -e HOME=/tmp)
    "$ENGINE" run --rm "${USER_ARGS[@]}" \
        -v "$PROJECT_DIR:/src:Z" -w /src \
        -e ZESTPEN_APPIMAGE_INNER=1 \
        -e CARGO_TARGET_DIR="/src/target/appimage-$SLUG" \
        -e APPIMAGE_OUT=/src/target/appimage \
        "$TAG" pkg/appimage/build-appimage.sh
    exit 0
fi

VERSION=$(grep '^version' Cargo.toml | head -1 | sed 's/.*"\(.*\)".*/\1/')
TARGET_DIR="${CARGO_TARGET_DIR:-target}"
OUT="${APPIMAGE_OUT:-target/appimage}"
WORK="$(realpath -m "$TARGET_DIR/appimage-work")"
APPDIR="$WORK/AppDir"
NAME="zestpen-$VERSION-x86_64.AppImage"
PLUGIN_SRC="$(pkg-config --variable=pluginsdir gstreamer-1.0)"
SCANNER="$(pkg-config --variable=pluginscannerdir gstreamer-1.0)/gst-plugin-scanner"
PLUGINS=(libgstcoreelements libgstapp libgstvideoconvertscale libgstx264 libgstnvcodec libgstvaapi)

cargo build --release --locked --bin zestpen-server

rm -rf "$WORK"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib/gstreamer-1.0" "$APPDIR/usr/libexec" "$WORK/icons" "$OUT"
install -m755 "$TARGET_DIR/release/zestpen-server" "$APPDIR/usr/bin/"
strip "$APPDIR/usr/bin/zestpen-server"
cp crates/zestpen-server/assets/icon.png "$WORK/icons/zestpen.png"
install -Dm644 LICENSE "$APPDIR/usr/share/doc/zestpen/LICENSE"
for plugin in "${PLUGINS[@]}"; do
    install -m644 "$PLUGIN_SRC/$plugin.so" "$APPDIR/usr/lib/gstreamer-1.0/"
done
install -m755 "$SCANNER" "$APPDIR/usr/libexec/gst-plugin-scanner"

HOST_LIBS=(
    "libpipewire-0.3.so*" "libstdc++.so*" "libgcc_s.so*"
    "libdbus-1.so*" "libsystemd.so*" "libudev.so*"
    "libwayland-*.so*" "libdrm*.so*" "libgbm.so*" "libva*.so*" "libX*.so*" "libxcb*.so*"
    "libEGL.so*" "libGL*.so*" "libOpenGL.so*"
)
EXCLUDES=()
for lib in "${HOST_LIBS[@]}"; do EXCLUDES+=(--exclude-library "$lib"); done

export NO_STRIP=1
linuxdeploy --appdir "$APPDIR" \
    --executable "$APPDIR/usr/bin/zestpen-server" \
    --deploy-deps-only "$APPDIR/usr/lib/gstreamer-1.0" \
    --deploy-deps-only "$APPDIR/usr/libexec/gst-plugin-scanner" \
    --desktop-file pkg/zestpen.desktop \
    --icon-file "$WORK/icons/zestpen.png" \
    "${EXCLUDES[@]}"

shopt -s nullglob
for lib in "${HOST_LIBS[@]}"; do
    rm -f "$APPDIR"/usr/lib/$lib
done
shopt -u nullglob

patchelf --set-rpath '$ORIGIN/..' "$APPDIR"/usr/lib/gstreamer-1.0/*.so
patchelf --set-rpath '$ORIGIN/../lib' "$APPDIR/usr/libexec/gst-plugin-scanner"

rm -f "$APPDIR/.DirIcon"
cp "$WORK/icons/zestpen.png" "$APPDIR/.DirIcon"

rm -f "$APPDIR/AppRun" "$APPDIR/AppRun.wrapped"
install -m755 "$SCRIPT_DIR/AppRun" "$APPDIR/AppRun"

rm -f "$OUT/$NAME" "$OUT/$NAME.zsync"
(cd "$OUT" && ARCH=x86_64 VERSION="$VERSION" appimagetool \
    --runtime-file /opt/runtime-x86_64 \
    -u "gh-releases-zsync|lemonxah|zestpen|latest|zestpen-*-x86_64.AppImage.zsync" \
    "$APPDIR" "$NAME")

echo ""
echo "AppImage built: $OUT/$NAME"
du -h "$OUT/$NAME" | cut -f1
