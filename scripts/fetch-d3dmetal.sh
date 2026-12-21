#!/bin/bash
#
# Copies Apple's D3DMetal out of the Game Porting Toolkit into Vendor/D3DMetal/<version>/, where
# build-app.sh picks it up. Vendor/ is never committed.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
# D3DMetal is not: it is Apple's, under Apple's own license (see THIRD-PARTY-NOTICES.md).
#
# Usage:
#   scripts/fetch-d3dmetal.sh ~/Downloads/Game_Porting_Toolkit_3.0.dmg
#   scripts/fetch-d3dmetal.sh "/Volumes/Evaluation environment for Windows games 3.0"
#
# Takes Apple's download (or the "Evaluation environment" image inside it), or an opened image.
# Only ever use Apple's own download from https://developer.apple.com/games/game-porting-toolkit/,
# never a copy from another app. Using it means agreeing to Apple's license, License.rtf.
#
# Everything is copied unchanged: redist/, License.rtf and Acknowledgements.rtf. A version with
# a checksum list in scripts/d3dmetal/ must match it; for a new version the list is written to
# Vendor/ for review.

set -euo pipefail
cd "$(dirname "$0")/.."
source_path="${1:?usage: fetch-d3dmetal.sh GAME_PORTING_TOOLKIT_DMG_OR_FOLDER}"

mounts="$(mktemp -d)"
cleanup() {
    for mount in "$mounts"/inner "$mounts"/outer; do
        if [[ -d "$mount" ]]; then hdiutil detach -quiet "$mount" || true; fi
    done
    rm -rf "$mounts"
}
trap cleanup EXIT

attach() {
    mkdir -p "$2"
    hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$2" "$1" > /dev/null || {
        echo "error: couldn't open $(basename "$1"). If it's already open, eject it or pass its folder in /Volumes instead." >&2
        exit 1
    }
}

folder="$source_path"
if [[ -f "$source_path" ]]; then
    echo "==> Opening $(basename "$source_path")"
    attach "$source_path" "$mounts/outer"
    folder="$mounts/outer"
fi
if [[ ! -d "$folder/redist" ]]; then
    inner="$(find "$folder" -maxdepth 1 -name 'Evaluation environment for Windows games*.dmg' | head -1)"
    [[ -n "$inner" ]] || { echo "error: no redist folder or Evaluation environment image in $source_path" >&2; exit 1; }
    echo "==> Opening $(basename "$inner")"
    attach "$inner" "$mounts/inner"
    folder="$mounts/inner"
fi

framework="$folder/redist/lib/external/D3DMetal.framework"
for path in "$framework/D3DMetal" "$folder/redist/lib/external/libd3dshared.dylib" \
    "$folder/redist/lib/wine/x86_64-windows/d3d11.dll" "$folder/License.rtf" "$folder/Acknowledgements.rtf"; do
    [[ -e "$path" ]] || { echo "error: ${path#"$folder"/} is missing" >&2; exit 1; }
done
version="$(plutil -extract CFBundleShortVersionString raw "$framework/Resources/Info.plist")"
[[ "$version" =~ ^[0-9][0-9A-Za-z.]*$ ]] || { echo "error: unexpected version '$version'" >&2; exit 1; }

vendor="Vendor/D3DMetal"
staging="$vendor/.staging-$$"
rm -rf "$staging"
mkdir -p "$staging"
echo "==> Copying D3DMetal $version"
ditto "$folder/redist" "$staging/redist"
cp "$folder/License.rtf" "$folder/Acknowledgements.rtf" "$staging/"
find "$staging" -name .DS_Store -delete
(cd "$staging" && find . -type f ! -name SHA256SUMS | LC_ALL=C sort | while IFS= read -r file; do shasum -a 256 "$file"; done > SHA256SUMS)

known="scripts/d3dmetal/$version.sha256"
if [[ -f "$known" ]]; then
    if ! diff -u "$known" "$staging/SHA256SUMS"; then
        rm -rf "$staging"
        echo "error: these files differ from Apple's $version as recorded in $known" >&2
        exit 1
    fi
    echo "==> Matches $known"
else
    echo "warning: no checksum list for $version yet. After checking the download and its license," >&2
    echo "         copy $vendor/$version/SHA256SUMS to $known." >&2
fi
codesign --verify "$staging/redist/lib/external/D3DMetal.framework"

rm -rf "${vendor:?}/$version"
mv "$staging" "$vendor/$version"
echo "==> Done: $vendor/$version ($(du -sh "$vendor/$version" | awk '{print $1}')), license: $vendor/$version/License.rtf"
