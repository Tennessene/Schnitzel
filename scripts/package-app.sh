#!/bin/bash
#
# Builds Schnitzel.app and packs it for download: build/dist/Schnitzel-<version>.zip and SHA256SUMS.
# It publishes nothing.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: scripts/package-app.sh
#   Needs D3DMetal (scripts/fetch-d3dmetal.sh). WITHOUT_D3DMETAL=1 packs an app without it, for
#   anyone whose use isn't non-commercial; the file name then ends in -without-d3dmetal.

set -euo pipefail
cd "$(dirname "$0")/.."
version="$(tr -d '[:space:]' < VERSION)"
if [[ -n "${WITHOUT_D3DMETAL:-}" ]]; then
    name="Schnitzel-$version-without-d3dmetal"
else
    [[ -d Vendor/D3DMetal/3.0 ]] || { echo "error: no D3DMetal; run scripts/fetch-d3dmetal.sh first, or set WITHOUT_D3DMETAL=1" >&2; exit 1; }
    name="Schnitzel-$version"
fi

scripts/build-app.sh
app="build/Schnitzel.app"
for file in LICENSE THIRD-PARTY-NOTICES.md; do
    [[ -f "$app/Contents/Resources/$file" ]] || { echo "error: $file is missing in the app" >&2; exit 1; }
done

dist="build/dist"
mkdir -p "$dist"
rm -f "$dist/$name.zip"
# ditto keeps the framework's symlinks and the signature.
ditto -c -k --norsrc --keepParent "$app" "$dist/$name.zip"

echo "==> Checking the archive"
check="$(mktemp -d)"
trap 'rm -rf "$check"' EXIT
ditto -x -k "$dist/$name.zip" "$check"
codesign --verify --strict "$check/Schnitzel.app"
# Nothing about the Mac that built it.
if grep -rlaF "$HOME" "$check/Schnitzel.app"; then
    echo "error: the files above contain the path of your home folder" >&2
    exit 1
fi
if [[ -z "${WITHOUT_D3DMETAL:-}" ]]; then
    known="$PWD/scripts/d3dmetal/3.0.sha256"
    (cd "$check/Schnitzel.app/Contents/Resources/D3DMetal/3.0" && shasum -a 256 --check --quiet "$known")
    codesign --verify "$check/Schnitzel.app/Contents/Resources/D3DMetal/3.0/redist/lib/external/D3DMetal.framework"
elif [[ -e "$check/Schnitzel.app/Contents/Resources/D3DMetal" ]]; then
    echo "error: D3DMetal is in the app" >&2
    exit 1
fi
(cd "$dist" && shasum -a 256 Schnitzel-*.zip > SHA256SUMS && cat SHA256SUMS)
echo "==> Done: $dist/$name.zip ($(du -h "$dist/$name.zip" | awk '{print $1}'))"
