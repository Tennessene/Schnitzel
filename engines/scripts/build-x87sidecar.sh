#!/bin/bash
#
# build-x87sidecar.sh: builds x87sidecar, which Wine patch 0020 uses for faster x87 in 32-bit programs.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: engines/scripts/build-x87sidecar.sh INPUTS_DIR OUTPUT_DIR
#   Installs OUTPUT_DIR/x87sidecar/bin/x87sidecar and its license. Needs CMake 3.27 or newer.
#
# The only arm64 program in the engine: it changes Rosetta's own ARM code in the running program,
# so it only makes sense on Apple Silicon. Only the plain version is built into the engine, not
# upstream's "x87sidecar_entitled", whose debugging rights Wine's cooperative mode doesn't need.

source "$(dirname "$0")/common.sh"

inputs="${1:?usage: build-x87sidecar.sh INPUTS_DIR OUTPUT_DIR}"
output="${2:?usage: build-x87sidecar.sh INPUTS_DIR OUTPUT_DIR}"
mkdir -p "$output"
inputs="$(cd "$inputs" && pwd)"
output="$(cd "$output" && pwd)"
prefix="$output/x87sidecar"
work="$output/work-x87sidecar"
rm -rf "$work" "$prefix"
mkdir -p "$prefix/bin" "$prefix/licenses" "$work"

command -v cmake > /dev/null || { echo "error: x87sidecar needs CMake" >&2; exit 1; }

step "Build x87sidecar $(input_field x87sidecar version)"
archive="$(input_archive "$inputs" x87sidecar)"
unpack "$archive" "$work/source"
# common.sh's flags are for x86_64; CMake sets its own.
env -u CFLAGS -u CXXFLAGS -u LDFLAGS cmake -S "$work/source" -B "$work/build" -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET"
env -u CFLAGS -u CXXFLAGS -u LDFLAGS cmake --build "$work/build" --target x87sidecar --parallel "$JOBS"
install -m 0755 "$work/build/bin/x87sidecar" "$prefix/bin/x87sidecar"
cp "$work/source/LICENSE" "$prefix/licenses/x87sidecar-LICENSE"

step "Check x87sidecar"
archs="$(lipo -archs "$prefix/bin/x87sidecar")"
[[ "$archs" == "arm64" ]] || { echo "error: x87sidecar is '$archs', not arm64" >&2; exit 1; }
build="$(vtool -show-build "$prefix/bin/x87sidecar")"
grep -Eq "^ *minos ${MACOSX_DEPLOYMENT_TARGET//./\\.}\$" <<< "$build" \
    || { echo "error: x87sidecar isn't built for macOS $MACOSX_DEPLOYMENT_TARGET" >&2; exit 1; }
echo "ok      x87sidecar $(input_field x87sidecar version), $archs"
summary "- x87sidecar: $(input_field x87sidecar version), arm64"
rm -rf "$work"
