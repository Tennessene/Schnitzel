#!/bin/bash
#
# build-wine.sh: builds CodeWeavers' Wine from the CrossOver source drop (milestone M4).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: engines/scripts/build-wine.sh INPUTS_DIR OUTPUT_DIR
#   Needs OUTPUT_DIR/deps from build-unix-libs.sh, OUTPUT_DIR/moltenvk from build-moltenvk.sh,
#   OUTPUT_DIR/mingw-gcc-{i686,x86_64} from build-toolchain.sh, OUTPUT_DIR/vkd3d from
#   build-vkd3d.sh (CodeWeavers' vkd3d, linked instead of Wine's bundled copy, as in CrossOver)
#   and OUTPUT_DIR/gstreamer from build-gstreamer.sh (for winegstreamer, M7).
#   Installs Wine into OUTPUT_DIR/wine (bin/, lib/wine/, share/wine/).
#
# A WoW64 build (64-bit and 32-bit Windows programs, 64-bit unix side) with MinGW-w64 GCC
# 13.2.0 for the Windows-side DLLs, the compiler CodeWeavers builds CrossOver's Wine with.
# Never llvm-mingw/Clang: see SCHNITZEL_PLAN.md ("Toolchain"). CodeWeavers' configure.ac
# already sets the macOS loader flags (the reserved low memory for Windows code);
# check-engine.sh verifies them afterwards.

source "$(dirname "$0")/common.sh"

inputs="${1:?usage: build-wine.sh INPUTS_DIR OUTPUT_DIR}"
output="${2:?usage: build-wine.sh INPUTS_DIR OUTPUT_DIR}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
deps="$output/deps"
moltenvk="$output/moltenvk"
install="$output/wine"
work="$output/work-wine"
[[ -f "$deps/lib/libgnutls.30.dylib" && -f "$moltenvk/lib/libMoltenVK.dylib" ]] \
    || { echo "error: build the libraries and MoltenVK first ($deps, $moltenvk)" >&2; exit 1; }
rm -rf "$install" "$work"
mkdir -p "$work"

step "Toolchain"
gcc32="$output/mingw-gcc-i686/bin/i686-w64-mingw32-gcc"
gcc64="$output/mingw-gcc-x86_64/bin/x86_64-w64-mingw32-gcc"
for compiler in "$gcc32" "$gcc64"; do
    [[ -x "$compiler" ]] || { echo "error: $compiler is missing; run build-toolchain.sh first" >&2; exit 1; }
    [[ "$("$compiler" -dumpversion)" == "$(input_field gcc version)" ]] \
        || { echo "error: $compiler is GCC $("$compiler" -dumpversion), expected $(input_field gcc version)" >&2; exit 1; }
done
# Wine needs a newer bison and flex than macOS has; Homebrew's are keg-only. They are looked
# up by path, not with brew: under Rosetta on Apple Silicon (the fallback build), Homebrew
# in /opt/homebrew refuses to run, so CI installs them natively before this script.
# SCHNITZEL_BUILD_TOOLS (set in CI) names build-tools.sh's folder, which also holds ccache.
tool_dir() {  # tool_dir NAME: the bin folder of NAME (build tools, or Homebrew's keg-only)
    local prefix
    if [[ -n "${SCHNITZEL_BUILD_TOOLS:-}" ]]; then  # build-tools.sh's pinned tools (CI)
        [[ -x "$SCHNITZEL_BUILD_TOOLS/bin/$1" ]] && { echo "$SCHNITZEL_BUILD_TOOLS/bin"; return; }
        echo "error: $1 isn't in SCHNITZEL_BUILD_TOOLS ($SCHNITZEL_BUILD_TOOLS); run build-tools.sh" >&2
        return 1
    fi
    for prefix in /usr/local /opt/homebrew; do
        [[ -x "$prefix/opt/$1/bin/$1" ]] && { echo "$prefix/opt/$1/bin"; return; }
    done
    if [[ "$(sysctl -n sysctl.proc_translated 2>/dev/null)" != 1 ]] && command -v brew > /dev/null; then
        brew install "$1" >&2 && echo "$(brew --prefix "$1")/bin" && return
    fi
    echo "error: Homebrew's $1 is missing (brew install $1)" >&2
    return 1
}
bison_dir="$(tool_dir bison)"
flex_dir="$(tool_dir flex)"
# The cross tools are all prefixed (x86_64-w64-mingw32-ld, ...), so they can't shadow the
# Mac's; Wine's winebuild finds them by prefix. The compilers are also named explicitly
# (i386_CC, x86_64_CC below), so no other MinGW in PATH (Homebrew's, say) can be picked up.
export PATH="$bison_dir:$flex_dir:$output/mingw-gcc-x86_64/bin:$output/mingw-gcc-i686/bin:$PATH"
echo "bison: $(command -v bison) ($(bison --version | awk 'NR==1 {print $NF}')), flex: $(command -v flex) ($(flex --version | awk '{print $NF}'))"
export CC=/usr/bin/clang CXX=/usr/bin/clang++
# SCHNITZEL_CCACHE=1 (CI) puts ccache in front of every compiler, the Mac's and both MinGW
# GCCs, so a rebuild after a small patch only compiles what changed. ccache returns the same
# object files the compiler would make; CCACHE_DIR and its other settings come from outside.
cc_wrap=""
if [[ "${SCHNITZEL_CCACHE:-}" == 1 ]]; then
    ccache_bin="$(command -v ccache)" || { echo "error: SCHNITZEL_CCACHE=1 but ccache isn't installed" >&2; exit 1; }
    cc_wrap="$ccache_bin "
    export CC="$cc_wrap$CC" CXX="$cc_wrap$CXX"
    "$ccache_bin" --version | awk 'NR==1'
    "$ccache_bin" --zero-stats > /dev/null
fi
$CC --version | awk 'NR==1'
"$gcc64" --version | awk 'NR==1'
"$gcc32" --version | awk 'NR==1'
bison --version | awk 'NR==1'
flex --version | awk 'NR==1'

gstreamer="$output/gstreamer"
[[ -f "$gstreamer/lib/pkgconfig/gstreamer-1.0.pc" ]] || { echo "error: $gstreamer is missing; run build-gstreamer.sh first" >&2; exit 1; }
export PKG_CONFIG_PATH="$deps/lib/pkgconfig:$gstreamer/lib/pkgconfig"
export CPPFLAGS="-I$deps/include"
# The rpaths let build tools that run during the build (sfnt2fon links FreeType) find the
# @rpath libraries. package-engine.sh removes these build paths again.
export LDFLAGS="$LDFLAGS -L$deps/lib -L$moltenvk/lib -Wl,-rpath,$deps/lib -Wl,-rpath,$moltenvk/lib"

step "Unpack CodeWeavers' Wine"
unpack_crossover "$inputs" wine "$work/source"
cat "$work/source/VERSION"

step "Apply Schnitzel's patches"
# engines/patches/wine/*.patch, in file name order. A patch that doesn't apply cleanly fails
# the build; the list goes into BUILDINFO.json (package-engine.sh).
patches=("$ENGINE_REPO"/engines/patches/wine/*.patch)
[[ -e "${patches[0]}" ]] || patches=()
: > "$work/patches.txt"
for patch in "${patches[@]}"; do
    (cd "$work/source" && patch -p1 --forward --batch --quiet < "$patch") \
        || { echo "error: $(basename "$patch") doesn't apply" >&2; exit 1; }
    echo "$(basename "$patch") $(shasum -a 256 "$patch" | awk '{print $1}')" >> "$work/patches.txt"
    echo "ok      $(basename "$patch")"
done

step "vkd3d"
# Wine links an external vkd3d with VKD3D_PE_CFLAGS and VKD3D_PE_LIBS, the same flags for both
# architectures. GCC ignores LIBRARY_PATH when cross-compiling, so each architecture's import
# libraries go into its own MinGW toolchain's library folder (the build's copy of it).
vkd3d="$output/vkd3d"
for pair in "x86_64-windows:$output/mingw-gcc-x86_64/x86_64-w64-mingw32/lib" "i386-windows:$output/mingw-gcc-i686/i686-w64-mingw32/lib"; do
    arch="${pair%%:*}" libdir="${pair#*:}"
    [[ -f "$vkd3d/$arch/lib/libvkd3d.dll.a" ]] || { echo "error: $vkd3d/$arch is missing; run build-vkd3d.sh first" >&2; exit 1; }
    [[ -d "$libdir" ]] || { echo "error: $libdir is missing" >&2; exit 1; }
    cp "$vkd3d/$arch/lib/"libvkd3d*.dll.a "$libdir/"
done
cat "$vkd3d/BUILDINFO.txt"
# vkd3d installs its headers in include/vkd3d (Automake's pkginclude). Wine's configure takes
# VKD3D_PE_CFLAGS as given without checking the headers, so a wrong path only shows up deep in
# the build (run 49428415039); check it here.
vkd3d_include="$vkd3d/include/vkd3d"
for header in vkd3d.h vkd3d_shader.h vkd3d_utils.h; do
    [[ -f "$vkd3d_include/$header" ]] || { echo "error: $vkd3d_include/$header is missing" >&2; exit 1; }
done

step "Configure"
mkdir -p "$work/build"
cd "$work/build"
configure_args=(
    --enable-archs=i386,x86_64 --with-mingw
    --disable-tests
    --with-coreaudio --with-cups --with-freetype --with-gnutls --with-inotify --with-opencl
    --with-pcap --with-sdl --with-vulkan
    --without-x --without-wayland --without-alsa --without-oss --without-pulse
    --without-capi --without-dbus --without-ffmpeg --without-fontconfig --without-gphoto
    --without-gssapi --with-gstreamer --without-krb5 --without-netapi --without-sane
    --without-udev --without-usb --without-v4l2
    i386_CC="$cc_wrap$gcc32" x86_64_CC="$cc_wrap$gcc64"
    VKD3D_PE_CFLAGS="-I$vkd3d_include" VKD3D_PE_LIBS="-lvkd3d -lvkd3d-shader -lvkd3d-utils"
)
"$work/source/configure" --prefix="$install" "${configure_args[@]}" 2>&1 | tee "$work/configure.log"

# configure only warns when a library is missing; Schnitzel's engine needs all of these.
config_h="$work/build/include/config.h"
missing=0
# SONAME_LIBVULKAN must name MoltenVK: CrossOver ships no separate Vulkan loader, and
# Wine's configure falls back to MoltenVK when it finds no libvulkan.
for define in SONAME_LIBFREETYPE SONAME_LIBGNUTLS SONAME_LIBVULKAN SONAME_LIBSDL2 HAVE_SYS_INOTIFY_H; do
    if grep -q "^#define $define" "$config_h"; then
        echo "ok      $(grep "^#define $define" "$config_h")"
    else
        echo "error: configure didn't enable $define" >&2
        missing=1
    fi
done
grep -q '^#define SONAME_LIBVULKAN "libMoltenVK.dylib"' "$config_h" \
    || { echo "error: Vulkan isn't MoltenVK: $(grep SONAME_LIBVULKAN "$config_h")" >&2; missing=1; }
# The Windows side must be built for both architectures (WoW64).
grep -q "^PE_ARCHS = .*i386" "$work/build/Makefile" && grep -q "^PE_ARCHS = .*x86_64" "$work/build/Makefile" \
    || { echo "error: configure didn't enable both i386 and x86_64 PE builds: $(grep "^PE_ARCHS" "$work/build/Makefile")" >&2; missing=1; }
# Every recorded library name must be a plain file name: Wine dlopens exactly this string.
if grep -E '^#define SONAME_' "$config_h" | grep -vE '^#define SONAME_[A-Z0-9_]+ "[A-Za-z0-9._+-]+\.dylib"$'; then
    echo "error: configure recorded library names that aren't plain file names (above)" >&2
    missing=1
fi
# And with the pinned GCC for both.
for pair in "i386_CC:$cc_wrap$gcc32" "x86_64_CC:$cc_wrap$gcc64"; do
    grep -qx "${pair%%:*} = ${pair#*:}" "$work/build/Makefile" \
        || { echo "error: configure didn't take ${pair#*:} as ${pair%%:*}: $(grep "^${pair%%:*} " "$work/build/Makefile")" >&2; missing=1; }
done
# winegstreamer (game videos) needs GStreamer found.
grep -q "^GSTREAMER_LIBS = .*-lgstreamer-1.0" "$work/build/Makefile" \
    || { echo "error: configure didn't find GStreamer: $(grep "^GSTREAMER_LIBS" "$work/build/Makefile")" >&2; missing=1; }
# And the external vkd3d, not the bundled one.
grep -q "^VKD3D_PE_LIBS = -lvkd3d -lvkd3d-shader -lvkd3d-utils" "$work/build/Makefile" \
    || { echo "error: configure didn't take the external vkd3d: $(grep "^VKD3D_PE_LIBS" "$work/build/Makefile")" >&2; missing=1; }
[[ $missing == 0 ]] || { grep -iE "won't be supported|not found" "$work/configure.log" >&2 || true; exit 1; }

step "Build (this is the long part)"
start=$(date +%s)
make -j"$JOBS" > "$work/make.log" 2>&1 || { tail -80 "$work/make.log" >&2; exit 1; }
echo "built in $(( ($(date +%s) - start) / 60 )) minutes"
[[ -z "$cc_wrap" ]] || "$ccache_bin" --show-stats | sed 's/^/        ccache: /'

step "Install"
make install > "$work/install.log" 2>&1 || { tail -40 "$work/install.log" >&2; exit 1; }
cp "$work/source/COPYING.LIB" "$work/source/LICENSE" "$work/source/AUTHORS" "$install/"
cp "$work/configure.log" "$install/configure.log"
# Recorded without the ccache wrapper: it doesn't change what gets built.
for arg in "${configure_args[@]}"; do printf '%s\n' "${arg/=$cc_wrap/=}"; done > "$install/configure-args.txt"
cp "$work/source/VERSION" "$install/wine-version.txt"  # "Wine version 11.0"
cp "$work/patches.txt" "$install/patches.txt"
for arch in i386-windows x86_64-windows x86_64-unix; do
    [[ -d "$install/lib/wine/$arch" ]] || { echo "error: lib/wine/$arch wasn't installed" >&2; exit 1; }
done
# vkd3d's DLLs next to Wine's, where CrossOver has them; wined3d.dll must import them.
# Not "objdump | grep -q": grep stops reading at the first match, objdump then fails with a
# broken pipe, and pipefail reports the import as missing exactly when it's there.
for arch in i386-windows x86_64-windows; do
    cp "$vkd3d/$arch/bin/"libvkd3d*.dll "$install/lib/wine/$arch/"
    imports="$(objdump -p "$install/lib/wine/$arch/wined3d.dll")"
    grep -q "DLL Name: libvkd3d-1.dll" <<< "$imports" \
        || { echo "error: $arch/wined3d.dll doesn't import libvkd3d-1.dll" >&2; exit 1; }
done
cp "$vkd3d/COPYING" "$install/COPYING.vkd3d"
[[ -f "$install/lib/wine/x86_64-unix/winegstreamer.so" ]] || { echo "error: winegstreamer.so wasn't built" >&2; exit 1; }
summary "- Wine: $(cat "$work/source/VERSION") (CodeWeavers' copy), built in $(( ($(date +%s) - start) / 60 )) minutes"
cd "$output"
rm -rf "$work"
