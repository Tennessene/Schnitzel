#!/bin/bash
#
# package-dxvk.sh: packs build-dxvk.sh's output into the DXVK archive that a release carries
# next to the engine: OUTPUT_DIR/dist/schnitzel-dxvk-VERSION.tar.xz and its .sha256.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: package-dxvk.sh OUTPUT_DIR VERSION
#   The archive holds schnitzel-dxvk-VERSION/{x64,x32}/*.dll, LICENSE (zlib) and BUILDINFO.txt.
#   VERSION is the engine's (they are built and released together).

set -euo pipefail
output="$(cd "${1:?usage: package-dxvk.sh OUTPUT_DIR VERSION}" && pwd)"
version="${2:?usage: package-dxvk.sh OUTPUT_DIR VERSION}"
[[ "$version" =~ ^[0-9A-Za-z.+-]+$ ]] || { echo "error: bad version '$version'" >&2; exit 1; }
built="$output/dxvk"
for file in x64/d3d11.dll x32/d3d11.dll LICENSE BUILDINFO.txt; do
    [[ -f "$built/$file" ]] || { echo "error: $built/$file is missing; run build-dxvk.sh first" >&2; exit 1; }
done
name="schnitzel-dxvk-$version"
stage="$output/work-dxvk-package"
rm -rf "$stage"
mkdir -p "$stage/$name" "$output/dist"
cp -R "$built/x64" "$built/x32" "$built/LICENSE" "$built/BUILDINFO.txt" "$stage/$name/"
# Packed like the engine (package-engine.sh): owner root, no macOS metadata files.
(cd "$stage" && COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -cf - "$name" | xz -T0 -9) \
    > "$output/dist/$name.tar.xz"
(cd "$output/dist" && shasum -a 256 "$name.tar.xz" > "$name.tar.xz.sha256" && cat "$name.tar.xz.sha256")
