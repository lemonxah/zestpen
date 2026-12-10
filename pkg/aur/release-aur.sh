#!/bin/bash
set -euo pipefail

REMOTE="${ZESTPEN_AUR:-ssh://aur@aur.archlinux.org/zestpen.git}"

usage() {
    cat <<'EOT'
Publish this version to the AUR. Takes PKGBUILD from this repo, fills in the
checksum of the GitHub tarball, writes .SRCINFO and pushes. The version must
already be tagged on GitHub.

Usage:
  pkg/aur/release-aur.sh [--rel N] [--build] [--no-push] [--dry-run]

  --rel N    pkgrel (default 1). Use N+1 to fix the package without a new version.
  --build    Build the package before pushing.
  --no-push  Prepare the commit in target/aur/zestpen and stop.
  --dry-run  Check the tools and print what would happen, change nothing.
EOT
}

REL=1 BUILD="" PUSH=1 DRY=""
while [ $# -gt 0 ]; do
    case "$1" in
        --rel)     REL="$2"; shift 2 ;;
        --build)   BUILD=1; shift ;;
        --no-push) PUSH=""; shift ;;
        --dry-run) DRY=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *)         echo "unknown option $1" >&2; exit 1 ;;
    esac
done

die() { echo "error: $*" >&2; exit 1; }

PROJECT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$PROJECT_DIR"
VERSION=$(grep '^version' Cargo.toml | head -1 | sed 's/.*"\(.*\)".*/\1/')
URL="https://github.com/lemonxah/zestpen/archive/v$VERSION.tar.gz"
DIR="$PROJECT_DIR/target/aur/zestpen"

for tool in git makepkg curl sha256sum; do
    command -v "$tool" >/dev/null || die "$tool not found"
done

echo "ZestPen $VERSION-$REL -> $REMOTE"
[ -z "$DRY" ] || exit 0

rm -rf "$DIR"
mkdir -p "$(dirname "$DIR")"
git clone -q "$REMOTE" "$DIR"

TARBALL="$(dirname "$DIR")/zestpen-$VERSION.tar.gz"
curl -fsSL -o "$TARBALL" "$URL" || die "could not download $URL. Is v$VERSION tagged and pushed?"
SUM=$(sha256sum "$TARBALL" | cut -d' ' -f1)

cp PKGBUILD "$DIR/PKGBUILD"
cd "$DIR"
sed -i "s/^pkgver=.*/pkgver=$VERSION/; s/^pkgrel=.*/pkgrel=$REL/; s/^sha256sums=.*/sha256sums=('$SUM')/" PKGBUILD
cp "$TARBALL" .
makepkg --verifysource
[ -z "$BUILD" ] || makepkg -f
makepkg --printsrcinfo > .SRCINFO

git add PKGBUILD .SRCINFO
if git diff --cached --quiet; then
    echo "The AUR already has $VERSION-$REL"
    exit 0
fi
git commit -qm "v$VERSION-$REL"
[ -n "$PUSH" ] || { echo "Committed in $DIR; not pushed (--no-push)."; exit 0; }
git push origin HEAD:master
echo "Published: https://aur.archlinux.org/packages/zestpen"
