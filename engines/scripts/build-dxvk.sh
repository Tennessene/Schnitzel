#!/bin/bash
#
# build-dxvk.sh: builds CodeWeavers' DXVK 1.10.3 (from the CrossOver source drop) for 32-bit
# and 64-bit Windows with the pinned MinGW-w64 GCC, the way CodeWeavers' own recipe does
# (dxvk/package-release.sh and dxvk/cxlab/build.yml in the drop).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: build-dxvk.sh INPUTS_DIR OUTPUT_DIR
#   INPUTS_DIR  the verified inputs (fetch.py --dest)
#   OUTPUT_DIR  must hold mingw-gcc-x86_64 and mingw-gcc-i686 from build-toolchain.sh;
#               gets OUTPUT_DIR/dxvk/{x64,x32}/*.dll (DXVK's own layout, which Schnitzel's
#               component inspector reads; CrossOver names them lib/dxvk/{x86_64,i386}-windows),
#               plus LICENSE and BUILDINFO.txt. package-dxvk.sh makes the archive.
#   SCHNITZEL_DXVK_GCC64 / SCHNITZEL_DXVK_GCC32 name other compilers, for local experiments
#   only (the compiler check is skipped then).
#
# The build tools (glslang, Meson, Ninja) are pinned in inputs.json and built here first;
# nothing else is downloaded. glslang is 11.1.0, the version in CodeWeavers' build image, so
# the shaders built into the DLLs come out the same. Never DXVK 2.x (it needs Vulkan features
# MoltenVK lacks).
#
# CrossOver ships d3d9, d3d10, d3d10_1, d3d10core and d3d11. dxgi is built and shipped too:
# CrossOver picks one graphics layer per bottle, but Schnitzel can give a game DXVK inside a
# D3DMetal Pfanne (per-game graphics), where DXVK's d3d11 would otherwise meet D3DMetal's dxgi.

source "$(dirname "$0")/common.sh"
source "$(dirname "$0")/meson-tools.sh"
inputs="$(cd "${1:?usage: build-dxvk.sh INPUTS_DIR OUTPUT_DIR}" && pwd)"
output="${2:?usage: build-dxvk.sh INPUTS_DIR OUTPUT_DIR}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
work="$output/work-dxvk"
install="$output/dxvk"
gcc64="${SCHNITZEL_DXVK_GCC64:-$output/mingw-gcc-x86_64/bin/x86_64-w64-mingw32-gcc}"
gcc32="${SCHNITZEL_DXVK_GCC32:-$output/mingw-gcc-i686/bin/i686-w64-mingw32-gcc}"
for compiler in "$gcc64" "$gcc32"; do
    [[ -x "$compiler" ]] || { echo "error: $compiler is missing; run build-toolchain.sh first" >&2; exit 1; }
done
rm -rf "$work" "$install"
mkdir -p "$work" "$install"

step "Ninja and Meson"
build_meson_tools "$inputs" "$work"

step "glslang"
unpack "$(input_archive "$inputs" glslang)" "$work/glslang"
# Only the compiler program; no optimizer (it needs SPIRV-Tools, which DXVK doesn't use).
# glslang 11.1.0 asks for CMake 3.14 policies in a way CMake 4 no longer accepts by default.
cmake -S "$work/glslang" -B "$work/glslang-build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_INSTALL_PREFIX="$work/tools" -DENABLE_OPT=OFF -DENABLE_HLSL=OFF -DBUILD_TESTING=OFF \
    -DENABLE_CTEST=OFF -DENABLE_GLSLANG_BINARIES=ON -DBUILD_EXTERNAL=OFF > "$work/glslang.log" 2>&1 \
    && cmake --build "$work/glslang-build" --target install >> "$work/glslang.log" 2>&1 \
    || { tail -40 "$work/glslang.log" >&2; exit 1; }
glslangValidator --version | awk 'NR==1'

step "Unpack CodeWeavers' DXVK"
unpack_crossover "$inputs" dxvk "$work/source"
version="$(sed -n "s/^project('dxvk'.* version : '\(v[^']*\)'.*/\1/p" "$work/source/meson.build")"
[[ "$version" == v1.10.* ]] || { echo "error: expected DXVK 1.10, found '$version'" >&2; exit 1; }
echo "DXVK $version"

# cross_file ARCH CPU COMPILER NOPTHREAD_DIR: a Meson cross file naming the pinned compiler by full path,
# so no other MinGW in PATH can be picked up.
cross_file() {
    local bin="${3%-gcc}"
    cat <<EOF
[binaries]
c = '$3'
cpp = '$bin-g++'
ar = '$bin-ar'
strip = '$bin-strip'
windres = '$bin-windres'

[properties]
needs_exe_wrapper = true

[built-in options]
# Since GCC 13, libstdc++'s headers no longer include <cstdint> on the way, and DXVK 1.10.3's
# sources rely on that (CodeWeavers build it with GCC 10). Including it first changes nothing
# else; DXVK 2.x added the includes itself.
cpp_args = ['-include', 'cstdint']
# Meson's dependency('threads') adds -pthread, so GCC asks for libpthread. The pinned toolchain
# uses Windows threads (like CodeWeavers' "10-win32" compiler) and has no winpthreads; DXVK
# 1.10 uses its own Windows thread wrapper and needs no pthread code (CrossOver's DXVK has
# none). An empty libpthread.a satisfies the flag; a real pthread use would fail to link.
c_link_args = ['-L$4']
cpp_link_args = ['-L$4']

[host_machine]
system = 'windows'
cpu_family = '$1'
cpu = '$2'
endian = 'little'
EOF
}

# build ARCH CPU COMPILER WINE_DIR
build() {
    step "DXVK for $4"
    local nopthread="$work/nopthread-$1"
    mkdir -p "$nopthread"
    rm -f "$nopthread/libpthread.a"
    "${3%-gcc}-ar" rcs "$nopthread/libpthread.a"
    cross_file "$1" "$2" "$3" "$nopthread" > "$work/cross-$1.txt"
    "$3" --version | awk 'NR==1'
    # The options of CodeWeavers' package-release.sh (release, stripped, no tests). The Mac
    # flags from common.sh are for Mac code only; Meson would pass them to the Windows compiler.
    env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS meson setup "$work/build-$1" "$work/source" --cross-file "$work/cross-$1.txt" \
        --buildtype release --strip --prefix "$work/install-$1" --bindir bin --libdir lib \
        -Denable_tests=false -Dbuild_id=false > "$work/meson-$1.log" 2>&1 \
        || { tail -40 "$work/meson-$1.log" >&2; exit 1; }
    env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CPPFLAGS ninja -C "$work/build-$1" -j "$JOBS" install > "$work/ninja-$1.log" 2>&1 \
        || { tail -60 "$work/ninja-$1.log" >&2; exit 1; }
    mkdir -p "$install/$4"
    cp "$work/install-$1/bin/"*.dll "$install/$4/"
    ls "$install/$4"
}
build x86_64 x86_64 "$gcc64" x64
build x86 i686 "$gcc32" x32

step "Check"
for dll in "$install"/x64/*.dll "$install"/x32/*.dll; do
    imports="$(objdump -p "$dll" | awk '/DLL Name/ {print $3}' | tr '\n' ' ')"
    echo "$(basename "$(dirname "$dll")")/$(basename "$dll"): $imports"
    if grep -qiE "pthread|libgcc|libstdc" <<< "$imports"; then
        echo "error: $(basename "$dll") imports a GCC or pthread runtime DLL" >&2
        exit 1
    fi
done
expected="d3d10.dll d3d10_1.dll d3d10core.dll d3d11.dll d3d9.dll dxgi.dll"
for arch in x64 x32; do
    found="$(cd "$install/$arch" && ls *.dll | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
    [[ "$found" == "$expected" ]] || { echo "error: $arch has '$found', expected '$expected'" >&2; exit 1; }
done
{
    echo "DXVK $version (CodeWeavers' CrossOver 26.3.0 source drop, sources/dxvk)"
    echo "Compilers: $("$gcc64" --version | awk 'NR==1'); $("$gcc32" --version | awk 'NR==1')"
    echo "glslang: $(glslangValidator --version | awk 'NR==1')"
    echo "Meson: $(meson --version), Ninja: $(ninja --version)"
} > "$install/BUILDINFO.txt"
cp "$work/source/LICENSE" "$install/LICENSE"
cat "$install/BUILDINFO.txt"
if [[ -z "${SCHNITZEL_DXVK_GCC64:-}${SCHNITZEL_DXVK_GCC32:-}" ]]; then
    python3 -I "$ENGINE_REPO/engines/scripts/check-pe-compiler.py" --dxvk "$install" "$(input_field gcc version)"
fi
summary "DXVK $version built: $(ls "$install/x64" | tr '\n' ' ')"
