#!/bin/bash
#
# Builds Schnitzel.app into ./build/
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage:
#   scripts/build-app.sh            release build (default)
#   scripts/build-app.sh debug      debug build
#
# Needs only the Xcode Command Line Tools (`xcode-select --install`), not full Xcode.
# The app is signed ad hoc, which is enough to run it on the Mac that built it.

set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sdk.sh

configuration="${1:-release}"
if [[ "$configuration" != "release" && "$configuration" != "debug" ]]; then
    echo "error: configuration must be 'release' or 'debug', got '$configuration'" >&2
    exit 1
fi

version="$(tr -d '[:space:]' < VERSION)"
# Build number: commit count, so every commit gets a higher number.
build_number="$(git rev-list --count HEAD 2>/dev/null || echo 1)"

echo "==> Building Schnitzel $version ($build_number), $configuration"
swift build -c "$configuration" --arch arm64
bin_dir="$(swift build -c "$configuration" --arch arm64 --show-bin-path)"

app="build/Schnitzel.app"
echo "==> Assembling $app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$bin_dir/Schnitzel" "$app/Contents/MacOS/Schnitzel"
# The compiler's debugging information names every source file with its path on this Mac, the
# user's name included. Function names stay, so crash reports can be read.
[[ "$configuration" == "debug" ]] || strip -S "$app/Contents/MacOS/Schnitzel"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp LICENSE "$app/Contents/Resources/LICENSE"
# Presets (Install page): only the JSON files, which the app reads at start.
mkdir -p "$app/Contents/Resources/recipes"
cp recipes/*.json "$app/Contents/Resources/recipes/"
# Licenses of components the app downloads, with links to their source.
cp -R LICENSES "$app/Contents/Resources/LICENSES"
# Winetricks (LGPL-2.1), pinned; see Resources/winetricks/README.md.
mkdir -p "$app/Contents/Resources/winetricks"
cp Resources/winetricks/winetricks Resources/winetricks/COPYING "$app/Contents/Resources/winetricks/"
cp THIRD-PARTY-NOTICES.md "$app/Contents/Resources/"
# Apple's D3DMetal, unchanged, for non-commercial use only (THIRD-PARTY-NOTICES.md). The app
# also works without it.
d3dmetal="Vendor/D3DMetal/3.0"
[[ -z "${WITHOUT_D3DMETAL:-}" ]] || d3dmetal="/nonexistent"
if [[ -d "$d3dmetal" ]]; then
    mkdir -p "$app/Contents/Resources/D3DMetal"
    ditto --clone "$d3dmetal" "$app/Contents/Resources/D3DMetal/3.0"
else
    echo "note: building without D3DMetal; scripts/fetch-d3dmetal.sh adds it" >&2
fi
sed -e "s/@VERSION@/$version/" -e "s/@BUILD@/$build_number/" \
    Resources/Info.plist > "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist" > /dev/null

echo "==> Signing (ad hoc)"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
if [[ -d "$d3dmetal" ]]; then
    # Signing the app must not have touched Apple's files.
    known="$PWD/scripts/d3dmetal/3.0.sha256"
    (cd "$app/Contents/Resources/D3DMetal/3.0" && shasum -a 256 --check --quiet "$known")
    echo "==> D3DMetal 3.0 included, unchanged"
fi

echo "==> Done: $(pwd)/$app"
