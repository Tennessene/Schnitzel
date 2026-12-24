#!/bin/bash
#
# check-engine.sh: checks a packaged engine folder before it is archived or released (M4).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: engines/scripts/check-engine.sh ENGINE_DIR
#   ENGINE_DIR is the unpacked engine (the folder holding bin/ and lib/).
#
# Checks:
#   - layout: bin/wine, bin/wineserver, lib/wine/{x86_64-unix,x86_64-windows,i386-windows},
#     share/wine, LICENSES/, BUILDINFO.json, SOURCE.md, version;
#   - the macOS loader: the second stage lib/wine/x86_64-unix/wine has a 0x1000 __PAGEZERO,
#     WINE_RESERVE at 0x1000 and WINE_TOP_DOWN at 0x7ff000000000 (see the 11.0_1 lesson
#     in SCHNITZEL_PLAN.md);
#   - every Mach-O file is x86_64 only (bin/x87sidecar: arm64 only), signed, and links only to the system or into the
#     package (macho.py check);
#   - every Windows-side (PE) file was built with the pinned MinGW-w64 GCC and nothing else
#     (check-pe-compiler.py);
#   - Apple's D3DMetal is not in the package (Schnitzel never distributes it);
#   - every Windows-side (PE) file carries Wine's builtin marker; Wine doesn't copy a file
#     without it into a prefix, so programs couldn't load it;
#   - vkd3d (M6): CodeWeavers' libvkd3d*.dll in both Windows folders, imported by wined3d.dll;
#   - GStreamer (M7): winegstreamer.so, GLib and GStreamer in lib/, CrossOver's plugin set in
#     lib/gstreamer-1.0;
#   - CodeWeavers' features are compiled in: the D3DMetal hooks in winemac.so, the
#     CX_APPLEGPTK_LIBD3DSHARED_PATH loader code in ntdll.so, and MSync in ntdll.so and
#     wineserver. Strings are used, not symbols, so the check also works on stripped files.

set -euo pipefail
engine="$(cd "${1:?usage: check-engine.sh ENGINE_DIR}" && pwd)"
repo="$(cd "$(dirname "$0")/../.." && pwd)"
failed=0
fail() { echo "error: $*" >&2; failed=1; }
ok() { echo "ok      $*"; }

echo "== Layout"
for path in bin/wine bin/wineserver bin/x87sidecar LICENSES/x87sidecar-LICENSE lib/wine/x86_64-unix/wine lib/wine/x86_64-unix/ntdll.so \
    lib/wine/x86_64-unix/winemac.so lib/wine/x86_64-windows/ntdll.dll lib/wine/i386-windows/ntdll.dll \
    lib/wine/x86_64-windows/wineboot.exe lib/wine/i386-windows/kernel32.dll share/wine/wine.inf \
    BUILDINFO.json SOURCE.md version LICENSES/Wine-COPYING.LIB; do
    [[ -e "$engine/$path" ]] && ok "$path" || fail "$path is missing"
done
for library in libfreetype.6.dylib libgnutls.30.dylib libgmp.10.dylib libSDL2-2.0.0.dylib libinotify.0.dylib libMoltenVK.dylib; do
    [[ -e "$engine/lib/$library" ]] && ok "lib/$library" || fail "lib/$library is missing"
done
for arch in x86_64-windows i386-windows; do
    for dll in libvkd3d-1.dll libvkd3d-shader-1.dll libvkd3d-utils-1.dll; do
        [[ -f "$engine/lib/wine/$arch/$dll" ]] && ok "lib/wine/$arch/$dll" || fail "lib/wine/$arch/$dll is missing"
    done
    # Not "objdump | grep -q": see build-wine.sh.
    imports="$(objdump -p "$engine/lib/wine/$arch/wined3d.dll" 2>/dev/null)" || imports=""
    if grep -q "DLL Name: libvkd3d-1.dll" <<< "$imports"; then
        ok "$arch/wined3d.dll uses the separate vkd3d"
    else
        fail "$arch/wined3d.dll doesn't import libvkd3d-1.dll"
    fi
done
if python3 -I - "$engine/lib/wine" <<'PY'
import pathlib, sys
checked, unmarked = 0, []
for folder in ("i386-windows", "x86_64-windows"):
    for path in sorted((pathlib.Path(sys.argv[1]) / folder).iterdir()):
        with open(path, "rb") as file:
            header = file.read(0x51)
        if header[:2] != b"MZ":
            continue
        checked += 1
        if header[0x40:] != b"Wine builtin DLL\0":
            unmarked.append(f"{folder}/{path.name}")
for name in unmarked:
    print(f"error: {name} has no Wine builtin marker", file=sys.stderr)
print(f"        {checked} Windows files checked for the marker")
sys.exit(1 if unmarked or not checked else 0)
PY
then ok "every Windows file carries Wine's builtin marker"; else fail "Windows files without Wine's builtin marker (above)"; fi
# Winetricks unpacks Microsoft's downloads with it (Schnitzel finds it in bin/).
for path in bin/cabextract LICENSES/cabextract-COPYING; do
    [[ -e "$engine/$path" ]] && ok "$path" || fail "$path is missing"
done
"$engine/bin/cabextract" --version > /dev/null 2>&1 && ok "cabextract runs" || fail "bin/cabextract doesn't run"

for path in lib/wine/x86_64-unix/winegstreamer.so lib/libglib-2.0.0.dylib lib/libgobject-2.0.0.dylib \
    lib/libgstreamer-1.0.0.dylib lib/libffi.8.dylib lib/libintl.8.dylib lib/libpcre2-8.0.dylib; do
    [[ -e "$engine/$path" ]] && ok "$path" || fail "$path is missing"
done
for plugin in coreelements typefindfunctions playback audioconvert audioresample videoconvertscale opengl \
    audioparsers avi deinterlace id3demux isomp4 videofilter wavparse applemedia videoparsersbad asf; do
    [[ -f "$engine/lib/gstreamer-1.0/libgst$plugin.dylib" ]] || fail "GStreamer plugin $plugin is missing"
done
ok "GStreamer plugins: $(ls "$engine/lib/gstreamer-1.0" 2>/dev/null | grep -c '\.dylib$')"
if [[ -f "$engine/BUILDINFO.json" ]]; then
    python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$engine/BUILDINFO.json" || fail "BUILDINFO.json isn't valid JSON"
fi

echo "== Loader"
loader="$engine/lib/wine/x86_64-unix/wine"
if [[ -f "$loader" ]]; then
    segment() {  # segment NAME: "vmaddr vmsize" of a segment in the loader
        otool -l "$loader" | awk -v name="$1" '
            $1 == "segname" && $2 == name { found = 1; next }
            found && $1 == "vmaddr" { addr = $2 }
            found && $1 == "vmsize" { print addr, $2; exit }'
    }
    read -r addr size <<< "$(segment __PAGEZERO)"
    [[ "${size:-}" == "0x0000000000001000" || "${size:-}" == "0x1000" ]] && ok "__PAGEZERO size $size" || fail "__PAGEZERO size is '${size:-none}', expected 0x1000"
    read -r addr size <<< "$(segment WINE_RESERVE)"
    [[ "$(( ${addr:-0} ))" == "$(( 0x1000 ))" ]] && ok "WINE_RESERVE at $addr (size $size)" || fail "WINE_RESERVE is at '${addr:-none}', expected 0x1000"
    read -r addr size <<< "$(segment WINE_TOP_DOWN)"
    [[ "$(( ${addr:-0} ))" == "$(( 0x7ff000000000 ))" ]] && ok "WINE_TOP_DOWN at $addr" || fail "WINE_TOP_DOWN is at '${addr:-none}', expected 0x7ff000000000"
fi

echo "== Mach-O files"
python3 -I "$repo/engines/scripts/macho.py" check "$engine" || failed=1

echo "== Windows-side compiler"
gcc_version="$(python3 -I -c 'import json,sys; print(next(e["version"] for e in json.load(open(sys.argv[1]))["inputs"] if e["id"]=="gcc"))' "$repo/engines/inputs.json")"
python3 -I "$repo/engines/scripts/check-pe-compiler.py" "$engine" "$gcc_version" || failed=1

echo "== No D3DMetal"
apple="$(find "$engine" \( -iname 'D3DMetal.framework' -o -iname 'libd3dshared.dylib' -o -iname 'D3DMetal' \) -print)"
[[ -z "$apple" ]] && ok "no D3DMetal.framework or libd3dshared.dylib" || fail "Apple's D3DMetal is in the package: $apple"

echo "== CodeWeavers' features"
has_string() {  # has_string FILE TEXT DESCRIPTION
    if [[ -f "$engine/$1" ]] && LC_ALL=C grep -aqF "$2" "$engine/$1"; then
        ok "$3 ($1 contains \"$2\")"
    else
        fail "$3 missing: $1 doesn't contain \"$2\""
    fi
}
has_string lib/wine/x86_64-unix/winemac.so "macdrv_d3dmtl" "D3DMetal hooks in the Mac driver"
has_string lib/wine/x86_64-unix/ntdll.so "CX_APPLEGPTK_LIBD3DSHARED_PATH" "D3DMetal loader support"
has_string lib/wine/x86_64-unix/ntdll.so "Server is running with WINEMSYNC" "MSync in ntdll"
has_string lib/wine/x86_64-unix/ntdll.so "WINEMSYNC" "MSync switch in ntdll"
has_string bin/wineserver "msync: up and running" "MSync in wineserver"
# Schnitzel's own patches (engines/patches/wine) are in the build. Windows DLLs keep their
# strings in UTF-16.
for arch in x86_64-windows i386-windows; do
    if python3 -I -c 'import sys; sys.exit(0 if "CommandLineAppend".encode("utf-16-le") in open(sys.argv[1],"rb").read() else 1)' \
        "$engine/lib/wine/$arch/kernelbase.dll" 2>/dev/null; then
        ok "per-program command line additions ($arch/kernelbase.dll, patch 0001)"
    else
        fail "patch 0001 missing: lib/wine/$arch/kernelbase.dll has no CommandLineAppend"
    fi
done
has_string lib/wine/x86_64-unix/ntdll.so "SCHNITZEL_WINE_GRAPHICS_PROGRAMS" "Wine's own graphics per program (patch 0002)"
has_string lib/wine/x86_64-unix/ntdll.so "SCHNITZEL_PROGRAM_NAMES" "proper program names (patch 0004)"
has_string lib/wine/x86_64-unix/ntdll.so "SCHNITZEL_FAST_X87_PROGRAMS" "faster x87 per program (patch 0020)"
has_string lib/wine/x86_64-unix/winemac.so "SCHNITZEL_FRAME_DIVISOR" "half the refresh rate (patch 0022)"
has_string lib/wine/x86_64-unix/winemac.so "SCHNITZEL_EXE_NAME" "names from program files (patch 0023)"
has_string lib/wine/x86_64-unix/ntdll.so "SCHNITZEL_ENV_%d_PROGRAMS" "environment variables per program (patch 0021)"
# Patch 0003: nothing users or macOS see names CodeWeavers or CrossOver. Only these files are
# checked: credits, licenses and CodeWeavers' internal names elsewhere stay.
name_check() {  # name_check FILE EXPECTED: FILE has EXPECTED and neither of the other names
    if python3 -I -c '
import sys
data = open(sys.argv[1], "rb").read()
has = lambda text: text.encode() in data or text.encode("utf-16-le") in data
old_user = "crossover\0".encode("utf-16-le")
sys.exit(0 if has(sys.argv[2]) and old_user not in data and not any(map(has, sys.argv[3:])) else 1)' \
        "$engine/$1" "$2" "codeweavers.com" "com.codeweavers" "CrossOver Web Browser" "CrossOver HTML engine" "CrossOver-Hosted" 2>/dev/null; then
        ok "Schnitzel's name ($1 has \"$2\", patch 0003)"
    else
        fail "patch 0003 missing: $1 doesn't have \"$2\" or still names CodeWeavers or CrossOver"
    fi
}
name_check lib/wine/x86_64-unix/wine "io.github.tennessene.Schnitzel.wineloader"
for arch in x86_64-windows i386-windows; do
    name_check "lib/wine/$arch/winedbg.exe" "github.com/Tennessene/Schnitzel/issues"
    name_check "lib/wine/$arch/ieframe.dll" "Schnitzel Web Browser"
    name_check "lib/wine/$arch/iexplore.exe" "Schnitzel HTML engine"
    name_check "lib/wine/$arch/advapi32.dll" "schnitzel"
    name_check "lib/wine/$arch/shell32.dll" "schnitzel"
done
# Symbols too, where the files still have them (informational).
symbols="$(nm "$engine/lib/wine/x86_64-unix/ntdll.so" 2>/dev/null)" || symbols=""
if grep -q '_msync_init$' <<< "$symbols"; then ok "ntdll.so has the msync_init symbol"; fi
symbols="$(nm "$engine/bin/wineserver" 2>/dev/null)" || symbols=""
if grep -q '_msync_init$' <<< "$symbols"; then ok "wineserver has the msync_init symbol"; fi

echo "== Size"
du -sh "$engine" | awk '{print "        " $1 " unpacked"}'

if [[ $failed != 0 ]]; then
    echo "engine check FAILED" >&2
    exit 1
fi
echo "engine check passed"
