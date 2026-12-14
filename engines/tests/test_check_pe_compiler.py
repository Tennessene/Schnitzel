#
# test_check_pe_compiler.py: tests for engines/scripts/check-pe-compiler.py (how it reads the
# DLLs a PE file imports)
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Run with: python3 -m unittest discover -s engines/tests
#

import contextlib
import importlib.util
import io
import struct
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "scripts" / "check-pe-compiler.py"
spec = importlib.util.spec_from_file_location("check_pe_compiler", SCRIPT)
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)

MARKER = b"GCC: (GNU) 13.2.0"
IMAGE_BASE = 0x10000000
SECTION_RVA, SECTION_OFFSET = 0x1000, 0x400


def build_pe(imports=(), delay_imports=(), old_style_delay=(), extra=b"", pe32_plus=False,
             import_rva=SECTION_RVA):
    """A minimal DLL: one section holding the import and delay-import tables, the DLL names,
    GCC's marker and `extra`. `old_style_delay` names use virtual addresses instead of RVAs."""
    section = bytearray(0x400)
    names_at = 0x200
    name_rvas = {}
    for name in (*imports, *delay_imports, *old_style_delay):
        name_rvas[name] = SECTION_RVA + names_at
        section[names_at:names_at + len(name) + 1] = name.encode() + b"\0"
        names_at += len(name) + 1
    for i, name in enumerate(imports):  # 20-byte descriptors, the name at offset 12
        struct.pack_into("<IIIII", section, 20 * i, 1, 0, 0, name_rvas[name], 1)
    delay_at = 0x100
    for i, name in enumerate(delay_imports):  # 32-byte descriptors: attributes 1 = RVAs
        struct.pack_into("<II", section, delay_at + 32 * i, 1, name_rvas[name])
    for i, name in enumerate(old_style_delay, start=len(delay_imports)):  # attributes 0 = VAs
        struct.pack_into("<II", section, delay_at + 32 * i, 0, IMAGE_BASE + name_rvas[name])
    tail = MARKER + b"\0" + extra
    section[0x380:0x380 + len(tail)] = tail

    optional_size = 240 if pe32_plus else 224
    headers = bytearray(SECTION_OFFSET)
    headers[:2] = b"MZ"
    struct.pack_into("<I", headers, 0x3C, 0x40)
    headers[0x40:0x44] = b"PE\0\0"
    struct.pack_into("<HHIIIHH", headers, 0x44, 0x8664 if pe32_plus else 0x14C, 1, 0, 0, 0,
                     optional_size, 0x2102)
    opt = 0x58
    if pe32_plus:
        struct.pack_into("<H", headers, opt, 0x20B)
        struct.pack_into("<Q", headers, opt + 24, IMAGE_BASE)
        struct.pack_into("<I", headers, opt + 108, 16)
        dirs = opt + 112
    else:
        struct.pack_into("<H", headers, opt, 0x10B)
        struct.pack_into("<I", headers, opt + 28, IMAGE_BASE)
        struct.pack_into("<I", headers, opt + 92, 16)
        dirs = opt + 96
    if imports:
        struct.pack_into("<II", headers, dirs + 8 * 1, import_rva, 20 * (len(imports) + 1))
    delay_count = len(delay_imports) + len(old_style_delay)
    if delay_count:
        struct.pack_into("<II", headers, dirs + 8 * 13, SECTION_RVA + delay_at, 32 * (delay_count + 1))
    section_header = opt + optional_size
    headers[section_header:section_header + 8] = b".idata\0\0"
    struct.pack_into("<IIII", headers, section_header + 8, len(section), SECTION_RVA, len(section),
                     SECTION_OFFSET)
    return bytes(headers) + bytes(section)


def run_dxvk_check(files):
    """Runs the check in --dxvk mode on files {"x64/name.dll": bytes}; returns (exit code, stderr)."""
    with tempfile.TemporaryDirectory() as root:
        for arch in ("x64", "x32"):
            (Path(root) / arch).mkdir()
        for rel, data in files.items():
            (Path(root) / rel).write_bytes(data)
        stderr = io.StringIO()
        argv = sys.argv
        sys.argv = ["check-pe-compiler.py", "--dxvk", root, "13.2.0"]
        try:
            with contextlib.redirect_stderr(stderr), contextlib.redirect_stdout(io.StringIO()):
                code = check.main()
        finally:
            sys.argv = argv
        return code, stderr.getvalue()


class PEImportsTests(unittest.TestCase):
    def test_reads_imports_of_both_architectures(self):
        for pe32_plus in (False, True):
            data = build_pe(imports=("KERNEL32.dll", "msvcrt.dll"), pe32_plus=pe32_plus)
            self.assertEqual(check.pe_imports(data), ["kernel32.dll", "msvcrt.dll"])

    def test_reads_delay_imports_with_rvas_and_addresses(self):
        for pe32_plus in (False, True):
            data = build_pe(imports=("KERNEL32.dll",), delay_imports=("libstdc++-6.dll",),
                            old_style_delay=("libgcc_s_dw2-1.dll",), pe32_plus=pe32_plus)
            self.assertEqual(check.pe_imports(data),
                             ["kernel32.dll", "libstdc++-6.dll", "libgcc_s_dw2-1.dll"])

    def test_no_import_table(self):
        self.assertEqual(check.pe_imports(build_pe()), [])

    def test_unreadable_headers(self):
        self.assertIsNone(check.pe_imports(b"MZ" + b"\0" * 100))
        broken = bytearray(build_pe(imports=("KERNEL32.dll",)))
        broken[0x40:0x44] = b"XX\0\0"
        self.assertIsNone(check.pe_imports(bytes(broken)))

    def test_tables_outside_the_file_are_unreadable(self):
        # An import table outside every section, and one cut off by the end of the file.
        self.assertIsNone(check.pe_imports(build_pe(imports=("KERNEL32.dll",), import_rva=0x9000)))
        self.assertIsNone(check.pe_imports(build_pe(imports=("KERNEL32.dll",))[:SECTION_OFFSET + 10]))


class RuntimeDependencyTests(unittest.TestCase):
    def test_crtbegin_text_is_not_a_dependency(self):
        # GCC's 32-bit crtbegin.o names libgcc_s_dw2-1.dll only to see whether it's loaded.
        data = build_pe(imports=("KERNEL32.dll", "msvcrt.dll"), extra=b"libgcc_s_dw2-1.dll\0")
        code, stderr = run_dxvk_check({"x64/d3d11.dll": build_pe(imports=("KERNEL32.dll",), pe32_plus=True),
                                       "x32/d3d11.dll": data})
        self.assertEqual((code, stderr), (0, ""))

    def test_crtbegin_name_fails_when_imported(self):
        code, stderr = run_dxvk_check({"x32/d3d11.dll": build_pe(imports=("KERNEL32.dll", "libgcc_s_dw2-1.dll"))})
        self.assertEqual(code, 1)
        self.assertIn("x32/d3d11.dll: imports libgcc_s_dw2-1.dll", stderr)

    def test_other_runtime_names_as_text_fail(self):
        # Wine's own delay loading isn't in the PE delay-import table, so any other runtime name
        # anywhere in a file counts.
        for name in ("libstdc++-6.dll", "libwinpthread-1.dll", "libssp-0.dll", "libgcc_s_seh-1.dll"):
            data = build_pe(imports=("KERNEL32.dll",), extra=name.encode() + b"\0", pe32_plus=True)
            code, stderr = run_dxvk_check({"x64/d3d11.dll": data})
            self.assertEqual(code, 1, name)
            self.assertIn(f"x64/d3d11.dll: mentions {name}", stderr)

    def test_imported_runtime_dlls_fail(self):
        code, stderr = run_dxvk_check({
            "x64/d3d11.dll": build_pe(imports=("KERNEL32.dll", "libgcc_s_seh-1.dll"), pe32_plus=True),
            "x32/d3d11.dll": build_pe(imports=("KERNEL32.dll",), delay_imports=("libwinpthread-1.dll",)),
        })
        self.assertEqual(code, 1)
        self.assertIn("x64/d3d11.dll: imports libgcc_s_seh-1.dll", stderr)
        self.assertIn("x32/d3d11.dll: imports libwinpthread-1.dll", stderr)

    def test_unreadable_import_table_fails(self):
        code, stderr = run_dxvk_check({"x64/d3d11.dll": build_pe(imports=("KERNEL32.dll",), import_rva=0x9000,
                                                                 pe32_plus=True)})
        self.assertEqual(code, 1)
        self.assertIn("import table can't be read", stderr)


if __name__ == "__main__":
    unittest.main()
