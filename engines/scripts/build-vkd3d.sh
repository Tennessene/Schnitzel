#!/bin/bash
#
# build-vkd3d.sh: builds CodeWeavers' vkd3d snapshot (from the CrossOver source drop) as
# Windows DLLs for 32-bit and 64-bit, with the pinned MinGW-w64 GCC, so Wine can link it
# instead of the older copy bundled in Wine's own source (M6).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: build-vkd3d.sh INPUTS_DIR OUTPUT_DIR
#   INPUTS_DIR  the verified inputs (fetch.py --dest)
#   OUTPUT_DIR  must hold mingw-gcc-x86_64 and mingw-gcc-i686 from build-toolchain.sh;
#               gets OUTPUT_DIR/vkd3d/include (shared headers) and
#               OUTPUT_DIR/vkd3d/{x86_64,i386}-windows/{bin/*.dll,lib/*.dll.a}.
#   SCHNITZEL_VKD3D_GCC64 / SCHNITZEL_VKD3D_GCC32 name other compilers, for local experiments.
#
# Why: CrossOver's wined3d.dll imports libvkd3d-1.dll, libvkd3d-shader-1.dll and
# libvkd3d-utils-1.dll, built from this snapshot (vkd3d 1.18 plus later development changes
# and two MoltenVK workarounds). Wine's own copy in libs/vkd3d is older. wined3d's Vulkan
# renderer, which CodeWeavers' Wine uses on macOS, translates every shader with vkd3d-shader.
# build-wine.sh passes VKD3D_PE_CFLAGS and VKD3D_PE_LIBS (Wine's documented way to use an
# external vkd3d) and ships the DLLs in lib/wine/<arch>-windows, as CrossOver does.
#
# Needs: autoconf, automake and libtool (vkd3d's snapshot has no generated configure),
# bison and flex (the pinned build tools, as for Wine), macOS's Perl (it has JSON), and
# Wine's widl, which is built here from the drop's Wine.

source "$(dirname "$0")/common.sh"
inputs="$(cd "${1:?usage: build-vkd3d.sh INPUTS_DIR OUTPUT_DIR}" && pwd)"
output="${2:?usage: build-vkd3d.sh INPUTS_DIR OUTPUT_DIR}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
work="$output/work-vkd3d"
install="$output/vkd3d"
gcc64="${SCHNITZEL_VKD3D_GCC64:-$output/mingw-gcc-x86_64/bin/x86_64-w64-mingw32-gcc}"
gcc32="${SCHNITZEL_VKD3D_GCC32:-$output/mingw-gcc-i686/bin/i686-w64-mingw32-gcc}"
for compiler in "$gcc64" "$gcc32"; do
    [[ -x "$compiler" ]] || { echo "error: $compiler is missing; run build-toolchain.sh first" >&2; exit 1; }
done
# The toolchains' other tools (x86_64-w64-mingw32-ar, -ranlib, -dlltool, ...) are found by
# their prefixed names in PATH: without them, libtool falls back to the Mac's ar and ranlib,
# which drop the Windows object files (an empty libvkd3d-common.a, then undefined
# vkd3d_dbg_printf). Prefixed, they can't shadow the Mac's own tools.
export PATH="$(dirname "$gcc64"):$(dirname "$gcc32"):$PATH"

# tool_dir NAME: the bin folder of NAME (as in build-wine.sh). In CI that is build-tools.sh's
# folder, which holds Autoconf, Automake and Libtool too.
tool_dir() {
    local prefix
    if [[ -n "${SCHNITZEL_BUILD_TOOLS:-}" ]]; then  # build-tools.sh's pinned tools (CI)
        [[ -x "$SCHNITZEL_BUILD_TOOLS/bin/$1" ]] && { echo "$SCHNITZEL_BUILD_TOOLS/bin"; return; }
        echo "error: $1 isn't in SCHNITZEL_BUILD_TOOLS ($SCHNITZEL_BUILD_TOOLS); run build-tools.sh" >&2
        return 1
    fi
    for prefix in /usr/local /opt/homebrew; do
        [[ -x "$prefix/opt/$1/bin/$1" ]] && { echo "$prefix/opt/$1/bin"; return; }
    done
    echo "error: Homebrew's $1 is missing (brew install $1)" >&2
    return 1
}
export PATH="$(tool_dir bison):$(tool_dir flex):$PATH"
echo "bison: $(command -v bison) ($(bison --version | awk 'NR==1 {print $NF}')), flex: $(command -v flex) ($(flex --version | awk '{print $NF}'))"
# vkd3d's build runs Perl scripts that need its JSON module. macOS's own Perl has it; the
# runners put Homebrew's Perl first in PATH, which doesn't (run 49422145141). configure
# takes PERL as given.
export PERL=/usr/bin/perl
for tool in autoreconf automake; do
    command -v "$tool" > /dev/null || { echo "error: $tool is missing" >&2; exit 1; }
done
command -v libtoolize > /dev/null || command -v glibtoolize > /dev/null \
    || { echo "error: libtool is missing (brew install libtool)" >&2; exit 1; }
"$PERL" -MJSON -e 1 || { echo "error: $PERL has no JSON module" >&2; exit 1; }
rm -rf "$work" "$install"
mkdir -p "$work" "$install"

step "Wine's widl (vkd3d generates its headers with it)"
unpack_crossover "$inputs" wine "$work/wine"
mkdir -p "$work/wine-tools"
# Only the build tools: no Windows side, no optional libraries. --enable-archs=x86_64 still
# makes configure look for a PE compiler, so it gets the pinned one by name (as build-wine.sh
# does); on a runner no other MinGW is in PATH.
(cd "$work/wine-tools" && "$work/wine/configure" --without-mingw --enable-archs=x86_64 --disable-tests \
    x86_64_CC="$gcc64" \
    --without-x --without-freetype --without-gnutls --without-cups --without-sdl --without-pcap \
    --without-opencl --without-vulkan --without-gstreamer --without-krb5 --without-netapi \
    --without-gphoto --without-sane --without-usb --without-v4l2 --without-capi --without-dbus \
    --without-ffmpeg --without-fontconfig --without-gssapi --without-udev --without-pulse \
    --without-oss --without-alsa --without-inotify --without-coreaudio > "$work/wine-tools.log" 2>&1 \
    && make -j "$JOBS" tools/widl/widl >> "$work/wine-tools.log" 2>&1) \
    || { tail -40 "$work/wine-tools.log" >&2; exit 1; }
widl="$work/wine-tools/tools/widl/widl"
"$widl" -V | awk 'NR==1'

step "Headers vkd3d builds against"
headers="$work/headers"
mkdir -p "$headers/vulkan"
unpack "$(input_archive "$inputs" vulkan-headers)" "$work/vulkan-headers"
cp -R "$work/vulkan-headers/include/vulkan/." "$headers/vulkan/"
cp -R "$work/vulkan-headers/include/vk_video" "$headers/" 2>/dev/null || true
# The SPIR-V headers, from Wine's bundled vkd3d (in the same drop), so nothing else is fetched.
cp "$work/wine/libs/vkd3d/include/vulkan/spirv.h" "$work/wine/libs/vkd3d/include/vulkan/GLSL.std.450.h" "$headers/vulkan/"
grep -m1 "VK_HEADER_VERSION " "$headers/vulkan/vulkan_core.h"

step "Unpack CodeWeavers' vkd3d"
unpack_crossover "$inputs" vkd3d "$work/source"
version="$(sed -n 's/^AC_INIT(\[vkd3d\],\[\([^]]*\)\].*/\1/p' "$work/source/configure.ac")"
echo "vkd3d $version (CodeWeavers' snapshot)"
# configure.ac needs pkg-config's Autoconf macros (pkg.m4). None of the build tools installs
# them (Homebrew's aclocal found the runner's pkgconf copy), so the drop's own copy is used:
# the one GnuTLS carries (pkg-config 0.29.2's, serial 12).
tar -xf "$(input_archive "$inputs" crossover-sources)" -O "$(crossover_path gnutls)/m4/pkg.m4" > "$work/source/m4/pkg.m4"
grep -q "PKG_PROG_PKG_CONFIG" "$work/source/m4/pkg.m4" || { echo "error: the drop's pkg.m4 is missing" >&2; exit 1; }
(cd "$work/source" && autoreconf -ifv > "$work/autoreconf.log" 2>&1) \
    || { tail -30 "$work/autoreconf.log" >&2; exit 1; }

# build ARCH TRIPLET COMPILER: configure, build and install vkd3d for one architecture.
build() {
    step "vkd3d for $1"
    local build="$work/build-$1" prefix="$install/$1"
    mkdir -p "$build"
    "$3" --version | awk 'NR==1'
    # The Mac flags from common.sh are for Mac code only. On Windows, vkd3d loads Vulkan as
    # vulkan-1.dll (Wine's); naming it saves configure from looking for a Vulkan import library,
    # and an empty pkg-config path keeps the Mac's libraries out of the Windows build. No
    # --without-metal: with it this snapshot's configure leaves am__fastdepOBJC undefined; the
    # Metal check finds no Metal headers for Windows anyway. -static-libgcc links GCC's helper
    # code in, as for Wine itself: the engine ships no GCC runtime DLLs.
    (cd "$build" && env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS \
        "$work/source/configure" --host="$2" --prefix="$prefix" \
        CC="$3" WIDL="$widl" CPPFLAGS="-I$headers" CFLAGS="-O2 -g0" LDFLAGS="-static-libgcc" \
        SONAME_LIBVULKAN=vulkan-1.dll PKG_CONFIG_LIBDIR=/nonexistent \
        --disable-demos --disable-tests --without-spirv-tools --without-ncurses --without-xcb \
        --without-opengl --disable-static > "$work/configure-$1.log" 2>&1) \
        || { tail -40 "$work/configure-$1.log" >&2; exit 1; }
    (cd "$build" && env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS make -j "$JOBS" install > "$work/make-$1.log" 2>&1) \
        || { grep -m20 -B2 -A4 "error" "$work/make-$1.log" >&2 || tail -40 "$work/make-$1.log" >&2; exit 1; }
    ls "$prefix/bin"
}
build x86_64-windows x86_64-w64-mingw32 "$gcc64"
build i386-windows i686-w64-mingw32 "$gcc32"

step "Check"
# The DLLs and import libraries Wine links (VKD3D_PE_LIBS) and CrossOver ships.
for arch in x86_64-windows i386-windows; do
    for dll in libvkd3d-1.dll libvkd3d-shader-1.dll libvkd3d-utils-1.dll; do
        [[ -f "$install/$arch/bin/$dll" ]] || { echo "error: $arch/bin/$dll is missing" >&2; exit 1; }
    done
    for lib in libvkd3d.dll.a libvkd3d-shader.dll.a libvkd3d-utils.dll.a; do
        [[ -f "$install/$arch/lib/$lib" ]] || { echo "error: $arch/lib/$lib is missing" >&2; exit 1; }
    done
    # Imports: only Windows' own DLLs and each other, no GCC or MinGW runtime DLLs.
    for dll in "$install/$arch/bin/"*.dll; do
        imports="$(objdump -p "$dll" 2>/dev/null | awk '/DLL Name/ {print $3}' | tr '\n' ' ')"
        echo "$arch/$(basename "$dll"): $imports"
        if grep -qiE "libgcc|libstdc\+\+|libwinpthread" <<< "$imports"; then
            echo "error: $(basename "$dll") depends on a GCC runtime DLL" >&2
            exit 1
        fi
    done
done
# One copy of the headers for both architectures (they're the same).
cp -R "$install/x86_64-windows/include" "$install/include"
cp "$work/source/COPYING" "$install/COPYING"
echo "vkd3d $version (CodeWeavers' CrossOver 26.3.0 source drop, sources/vkd3d)" > "$install/BUILDINFO.txt"
summary "vkd3d $version built: $(ls "$install/x86_64-windows/bin" | tr '\n' ' ')"
