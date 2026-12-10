#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

cd "$PROJECT_DIR"

if [ "${1:-}" != "--container" ] && [ ! -f /etc/debian_version ]; then
    echo "Not a Debian/Ubuntu system: building in an ubuntu:24.04 container instead"
    set -- --container
fi

if [ "${1:-}" = "--container" ]; then
    IMAGE="${2:-ubuntu:24.04}"
    ENGINE=$(command -v podman || command -v docker || true)
    [ -n "$ENGINE" ] || { echo "podman or docker is required for --container" >&2; exit 1; }
    TAG="zestpen-deb-build:${IMAGE//[:\/]/-}"
    "$ENGINE" build --build-arg "BASE=$IMAGE" -t "$TAG" -f "$SCRIPT_DIR/Containerfile" "$SCRIPT_DIR"
    USER_ARGS=()
    [[ "$ENGINE" == *docker ]] && USER_ARGS=(--user "$(id -u):$(id -g)" -e HOME=/tmp)
    "$ENGINE" run --rm "${USER_ARGS[@]}" \
        -v "$PROJECT_DIR:/src:Z" -w /src \
        -e CARGO_TARGET_DIR="/src/target/deb-${IMAGE//[:\/]/-}" \
        -e DEB_SUFFIX="${IMAGE//[:\/]/}" \
        "$TAG" pkg/deb/build-deb.sh
    exit 0
fi

VERSION=$(grep '^version' Cargo.toml | head -1 | sed 's/.*"\(.*\)".*/\1/')
ARCH=$(dpkg --print-architecture)
TARGET_DIR="${CARGO_TARGET_DIR:-target}"
DEB_VERSION="${VERSION}${DEB_SUFFIX:+-$DEB_SUFFIX}"
PKG_DIR="$SCRIPT_DIR/zestpen_${DEB_VERSION}_${ARCH}"

echo "Building ZestPen v${DEB_VERSION} .deb for ${ARCH}..."

cargo build --release --locked --bin zestpen-server

rm -rf "$PKG_DIR"
mkdir -p "$PKG_DIR/DEBIAN"

install -Dm755 "$TARGET_DIR/release/zestpen-server" "$PKG_DIR/usr/bin/zestpen-server"
strip "$PKG_DIR/usr/bin/zestpen-server"
install -Dm644 pkg/zestpen.desktop "$PKG_DIR/usr/share/applications/zestpen.desktop"
install -Dm644 crates/zestpen-server/assets/icon.png "$PKG_DIR/usr/share/icons/hicolor/256x256/apps/zestpen.png"
install -Dm644 pkg/60-zestpen.rules "$PKG_DIR/usr/lib/udev/rules.d/60-zestpen.rules"
install -Dm644 LICENSE "$PKG_DIR/usr/share/doc/zestpen/copyright"
install -m755 "$SCRIPT_DIR/debian/postinst" "$PKG_DIR/DEBIAN/postinst"

SHLIBS_DIR=$(mktemp -d)
trap 'rm -rf "$SHLIBS_DIR"' EXIT
mkdir -p "$SHLIBS_DIR/debian"
printf 'Source: zestpen\n\nPackage: zestpen\nArchitecture: any\n' > "$SHLIBS_DIR/debian/control"
SHLIBS_DEPENDS=$(cd "$SHLIBS_DIR" && dpkg-shlibdeps -O "$PKG_DIR/usr/bin/zestpen-server" \
    | sed -n 's/^shlibs:Depends=//p')

field() {
    sed -n "/^$1:/,/^[^ ]/p" "$SCRIPT_DIR/debian/control" | grep '^ ' | grep -v '\${' | tr -d '\n' | sed 's/^ *//; s/,* *$//'
}

INSTALLED_SIZE=$(du -sk "$PKG_DIR" | cut -f1)

cat > "$PKG_DIR/DEBIAN/control" <<EOC
Package: zestpen
Version: ${DEB_VERSION}
Section: graphics
Priority: optional
Architecture: ${ARCH}
Depends: ${SHLIBS_DEPENDS}, $(field Depends)
Recommends: $(field Recommends)
Installed-Size: ${INSTALLED_SIZE}
Maintainer: Ryno Kotze <lemon.xah@gmail.com>
Homepage: https://github.com/lemonxah/zestpen
$(sed -n '/^Description:/,$p' "$SCRIPT_DIR/debian/control")
EOC

dpkg-deb --build --root-owner-group "$PKG_DIR"
rm -rf "$PKG_DIR"

echo ""
echo "Package built: ${PKG_DIR}.deb"
