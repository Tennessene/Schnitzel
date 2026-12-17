#!/bin/bash
#
# build-tools.sh: the tools the engine build runs on the build machine (none of them is in the
# engine): GNU m4, Bison and flex (Wine, vkd3d and GStreamer generate parsers with them),
# Autoconf, Automake and Libtool (vkd3d's snapshot has no generated configure), and ccache
# (Wine rebuilds). Pinned in engines/build-tools.json and built from source, except ccache,
# whose official macOS binary needs nothing but the system's own libraries.
#
# Why not Homebrew: since September 2026 Homebrew has no prebuilt packages for Intel Macs, so
# on the Intel runners it compiled every tool and dependency from source, ccache's pulling in
# CMake, Python and LLVM (over 1 h 40 min before the Wine build could start, run 49393922107).
# These take a few minutes once and are then cached. See SCHNITZEL_PLAN.md, "Build tools".
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: build-tools.sh INPUTS_DIR OUTPUT_DIR
#   Installs into OUTPUT_DIR/build-tools (bin/ goes first in PATH, or is named by
#   SCHNITZEL_BUILD_TOOLS for build-wine.sh, build-vkd3d.sh and build-gstreamer.sh).
#   Libtool's programs are installed as glibtool and glibtoolize (as Homebrew does), plus a
#   libtoolize link for autoreconf, so Apple's own libtool isn't shadowed.

source "$(dirname "$0")/common.sh"
inputs="${1:?usage: build-tools.sh INPUTS_DIR OUTPUT_DIR}"
output="${2:?usage: build-tools.sh INPUTS_DIR OUTPUT_DIR}"
mkdir -p "$inputs" "$output"
inputs="$(cd "$inputs" && pwd)"
output="$(cd "$output" && pwd)"
pins="$ENGINE_REPO/engines/build-tools.json"
ENGINE_INPUTS_JSON="$pins"  # input_field reads the build tools' pins
prefix="$output/build-tools"
work="$output/work-build-tools"
rm -rf "$prefix" "$work"
mkdir -p "$prefix/bin" "$prefix/licenses" "$work"
export PATH="$prefix/bin:$PATH"
# These run only on the build machine: no deployment-target availability errors.
export CFLAGS="-O2 -arch x86_64" CXXFLAGS="-O2 -arch x86_64" LDFLAGS="-arch x86_64"

# tool_archive ID: the verified archive of a build tool (downloaded if needed, with the
# sources mirror as fallback).
tool_archive() {
    python3 "$ENGINE_REPO/engines/scripts/fetch.py" --inputs "$pins" --dest "$inputs" --only "$1" > /dev/null || return 1
    echo "$inputs/$(input_field "$1" file)"
}

# build_gnu ID LICENSE_FILE [CONFIGURE_ARGUMENTS...]: configure, make, make install.
build_gnu() {
    local id="$1" license="$2" archive
    shift 2
    step "$(input_field "$id" name) $(input_field "$id" version)"
    archive="$(tool_archive "$id")"  # On its own line, so a failure stops the script.
    unpack "$archive" "$work/$id"
    (cd "$work/$id" && ./configure --prefix="$prefix" --disable-dependency-tracking "$@" > "$work/$id.log" 2>&1 \
        && make -j"$JOBS" >> "$work/$id.log" 2>&1 && make install >> "$work/$id.log" 2>&1) \
        || { tail -40 "$work/$id.log" >&2; exit 1; }
    cp "$work/$id/$license" "$prefix/licenses/$id-$license"
}

build_gnu m4 COPYING
# Autoconf, Bison and flex record the m4 they were configured with and run it later.
export M4="$prefix/bin/m4"
build_gnu autoconf COPYING
build_gnu automake COPYING
build_gnu libtool COPYING --program-prefix=g
ln -sf glibtoolize "$prefix/bin/libtoolize"
build_gnu bison COPYING --disable-nls
# Static libfl only: its shared library doesn't link on macOS (undefined yylex), and nothing
# here uses libfl, only the flex program.
build_gnu flex COPYING --disable-nls --disable-shared

step "ccache $(input_field ccache version) (official macOS binary)"
ccache_archive="$(tool_archive ccache)"
unpack "$ccache_archive" "$work/ccache"
cp "$work/ccache/ccache" "$prefix/bin/ccache"
cp "$work/ccache/LICENSE.md" "$prefix/licenses/ccache-LICENSE.md"

step "Check"
lipo "$prefix/bin/ccache" -verify_arch x86_64 || { echo "error: ccache has no x86_64 code" >&2; exit 1; }
for tool in m4 autoconf automake glibtoolize bison flex; do
    "$prefix/bin/$tool" --version | awk -v t="$tool" 'NR==1 {print "        " t ": " $0}'
done
# ccache only runs where the build runs it (CI); it's checked there by build-wine.sh.
expected="m4 $(input_field m4 version), Autoconf $(input_field autoconf version), Automake $(input_field automake version), Libtool $(input_field libtool version), Bison $(input_field bison version), flex $(input_field flex version)"
for pair in "m4 m4" "autoconf autoconf" "automake automake" "glibtoolize libtool" "bison bison" "flex flex"; do
    set -- $pair
    "$prefix/bin/$1" --version | awk 'NR==1' | grep -qF "$(input_field "$2" version)" \
        || { echo "error: $1 isn't version $(input_field "$2" version)" >&2; exit 1; }
done
summary "Build tools: $expected, ccache $(input_field ccache version)"
rm -rf "$work"
