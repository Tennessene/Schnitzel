#!/usr/bin/env python3
#
# check-pe-compiler.py: checks that every Windows-side (PE) file of an engine was built with
# the pinned MinGW-w64 GCC, and none with another compiler (M4, see SCHNITZEL_PLAN.md,
# "Toolchain": CodeWeavers' kernelbase.dll built with Clang breaks Steam and the Rockstar
# Games Launcher).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: check-pe-compiler.py ENGINE_DIR GCC_VERSION
#        check-pe-compiler.py --dxvk DXVK_DIR GCC_VERSION
#   Looks at every file starting with "MZ" in lib/wine/i386-windows and lib/wine/x86_64-windows
#   (with --dxvk: in DXVK's x64 and x32 folders, where every DLL must carry the marker; DXVK is
#   built with the same GCC first, and compared with CrossOver's GCC 10 build, see the plan).
#   GCC records "GCC: (GNU) <version>" in each object file it compiles; the check fails if a
#   file has another GCC version or any Clang marker, if one of the core DLLs below lacks the
#   expected marker, or if a file imports one of GCC's or MinGW's runtime DLLs (the engine ships
#   none; libgcc must be linked in statically). Runtime DLL names are found by searching the
#   whole file, which also covers Wine's own delay loading (winebuild's descriptors, which the
#   PE delay-import table doesn't list). One exception: GCC's 32-bit startup code (crtbegin.o,
#   DWARF-2 exceptions, libgcc/config/i386/cygming-crtbegin.c) contains the text
#   "libgcc_s_dw2-1.dll" because it checks whether that DLL is already loaded and otherwise uses
#   the linked-in copy, which isn't a dependency. That name is accepted as text, but a file must
#   not import it (import table) or delay-import it (PE delay-import table).
#   Every other file must carry the marker too, except the few in NO_CODE: type libraries, resource-only and forwarding modules with no
#   compiled C code (the same ones CrossOver 26.3's Wine has without a marker). Clang builds
#   often carry no marker at all, so "no marker" is only accepted for those names.

import os
import re
import struct
import sys

CORE = ("ntdll.dll", "kernelbase.dll", "kernel32.dll", "user32.dll", "win32u.dll", "gdi32.dll",
        "ws2_32.dll", "advapi32.dll", "ole32.dll", "wined3d.dll", "winemac.drv", "wineboot.exe")
NO_CODE = {"activeds.tlb", "apisetschema.dll", "icmp.dll", "light.msstyles", "lz32.dll", "mferror.dll",
           "mshtml.tlb", "msimsg.dll", "normaliz.dll", "security.dll", "sfc.dll", "shdoclc.dll",
           "stdole2.tlb", "stdole32.tlb", "tzres.dll", "usp10.dll", "wmi.dll"}
RUNTIME_DLLS = ("libgcc_s_", "libstdc++-6.dll", "libwinpthread-1.dll", "libssp-0.dll")
RUNTIME_NAME = re.compile(rb"(?i)(libgcc_s_[a-z0-9_.-]*|libstdc\+\+-6\.dll|libwinpthread-1\.dll|libssp-0\.dll)")
CRTBEGIN_PROBE = "libgcc_s_dw2-1.dll"


def pe_imports(data):
    """The DLL names in a PE file's import and delay-import tables (lowercase), or None if the
    headers can't be read."""
    try:
        pe = struct.unpack_from("<I", data, 0x3C)[0]
        if data[pe:pe + 4] != b"PE\0\0":
            return None
        sections_count, optional_size = struct.unpack_from("<H", data, pe + 6)[0], struct.unpack_from("<H", data, pe + 20)[0]
        opt = pe + 24
        magic = struct.unpack_from("<H", data, opt)[0]
        if magic == 0x10B:
            image_base, dirs_count, dirs = struct.unpack_from("<I", data, opt + 28)[0], struct.unpack_from("<I", data, opt + 92)[0], opt + 96
        elif magic == 0x20B:
            image_base, dirs_count, dirs = struct.unpack_from("<Q", data, opt + 24)[0], struct.unpack_from("<I", data, opt + 108)[0], opt + 112
        else:
            return None
        sections = []
        for i in range(sections_count):
            vsize, va, raw_size, raw_offset = struct.unpack_from("<IIII", data, opt + optional_size + 40 * i + 8)
            sections.append((va, raw_size, raw_offset))  # only what the file holds

        def offset(rva):
            for va, size, raw_offset in sections:
                if va <= rva < va + size:
                    if raw_offset + rva - va >= len(data):
                        raise ValueError(f"RVA {rva:#x} past the end of the file")
                    return raw_offset + rva - va
            raise ValueError(f"RVA {rva:#x} outside every section")

        def name_at(rva):
            start = offset(rva)
            return data[start:data.index(b"\0", start)].decode("ascii", "replace").lower()

        def record(at, size):
            if at + size > len(data):
                raise ValueError("table runs past the end of the file")
            return data[at:at + size]

        def directory(index):
            return struct.unpack_from("<II", data, dirs + 8 * index) if index < dirs_count else (0, 0)

        names = []
        rva, size = directory(1)  # imports: 20-byte descriptors, the name's RVA at offset 12
        if rva and size:
            at = offset(rva)
            while any(record(at, 20)):
                names.append(name_at(struct.unpack_from("<I", data, at + 12)[0]))
                at += 20
        rva, size = directory(13)  # delay imports: 32-byte descriptors, attributes then the name
        if rva and size:
            at = offset(rva)
            while any(record(at, 32)):
                attributes, name = struct.unpack_from("<II", data, at)
                names.append(name_at(name if attributes & 1 else name - image_base))
                at += 32
        return names
    except (struct.error, ValueError):
        return None


def main():
    args = sys.argv[1:]
    dxvk = bool(args) and args[0] == "--dxvk"
    if dxvk:
        args = args[1:]
    if len(args) != 2:
        raise SystemExit("usage: check-pe-compiler.py [--dxvk] DIR GCC_VERSION")
    root, version = args
    folders = ([("x64", os.path.join(root, "x64")), ("x32", os.path.join(root, "x32"))] if dxvk else
               [(arch, os.path.join(root, "lib", "wine", arch)) for arch in ("i386-windows", "x86_64-windows")])
    expected = f"GCC: (GNU) {version}".encode()
    marker = re.compile(rb"GCC: \([^)]*\) [0-9][0-9.]*")
    problems, checked, unmarked = [], 0, []
    for arch, folder in folders:
        if not os.path.isdir(folder):
            problems.append(f"{arch}: folder missing")
            continue
        for name in sorted(os.listdir(folder)):
            path = os.path.join(folder, name)
            if os.path.islink(path) or not os.path.isfile(path):
                continue
            with open(path, "rb") as f:
                data = f.read()
            if data[:2] != b"MZ":
                continue
            checked += 1
            rel = f"{arch}/{name}"
            markers = set(marker.findall(data))
            others = sorted(m.decode() for m in markers if m != expected)
            if others:
                problems.append(f"{rel}: built with {', '.join(others)}")
            if expected not in markers:
                if not dxvk and name.lower() in NO_CODE and not markers and name.lower() not in CORE:
                    unmarked.append(rel)
                else:
                    problems.append(f"{rel}: no '{expected.decode()}' marker")
            if b"clang version" in data or b"Apple clang" in data:
                problems.append(f"{rel}: contains a Clang marker")
            imports = pe_imports(data)
            if imports is None:
                problems.append(f"{rel}: its import table can't be read")
            else:
                for dll in imports:
                    if dll.startswith(RUNTIME_DLLS):
                        problems.append(f"{rel}: imports {dll}")
            for name in sorted({m.decode().lower() for m in RUNTIME_NAME.findall(data)} - {CRTBEGIN_PROBE}):
                if imports is None or name not in imports:
                    problems.append(f"{rel}: mentions {name}")
    for p in problems[:60]:
        print(f"error: {p}", file=sys.stderr)
    if len(problems) > 60:
        print(f"error: … and {len(problems) - 60} more", file=sys.stderr)
    if not checked:
        print("error: no PE files found", file=sys.stderr)
        return 1
    print(f"checked {checked} PE files: {'all compiled ones built with ' + expected.decode() if not problems else str(len(problems)) + ' problems'}"
          f"; {len(unmarked)} contain no compiled code")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
