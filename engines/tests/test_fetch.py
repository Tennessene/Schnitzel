#
# test_fetch.py: tests for engines/scripts/fetch.py
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Run with: python3 -m unittest discover -s engines/tests
#

import copy
import hashlib
import json
import socket
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
import fetch  # noqa: E402

INPUTS = Path(__file__).resolve().parent.parent / "inputs.json"


def entry_for(path, **overrides):
    data = path.read_bytes()
    entry = {
        "id": "test", "name": "Test", "version": "1", "file": path.name + ".out",
        "url": path.as_uri(), "sha256": hashlib.sha256(data).hexdigest(), "size": len(data),
        "license": "MIT", "checksumSource": "test", "milestone": "M1",
    }
    entry.update(overrides)
    return entry


class ValidateTests(unittest.TestCase):
    def test_the_real_inputs_file_is_valid(self):
        inputs = fetch.validate(fetch.load(INPUTS))
        ids = {entry["id"] for entry in inputs}
        for required in ("crossover-sources", "binutils", "gcc", "mingw-w64", "mpfr", "mpc", "gmp", "nettle", "freetype", "sdl2",
                         "libinotify-kqueue", "dxmt", "dxmt-license"):
            self.assertIn(required, ids)

    def test_the_crossover_drop_lists_the_five_modified_components(self):
        drop = next(e for e in fetch.load(INPUTS)["inputs"] if e["id"] == "crossover-sources")
        components = {p["component"] for p in drop["provides"] if p["modifiedByCodeWeavers"]}
        self.assertEqual(components, {"wine", "gnutls", "moltenvk", "vkd3d", "dxvk"})

    def test_rejects_bad_entries_and_names_every_problem(self):
        document = fetch.load(INPUTS)
        bad = copy.deepcopy(document)
        bad["inputs"][0]["sha256"] = "ABC"
        bad["inputs"][1]["url"] = "http://example.com/file"
        bad["inputs"][2]["file"] = "../escape"
        bad["inputs"][3]["id"] = bad["inputs"][4]["id"]
        del bad["inputs"][5]["license"]
        with self.assertRaises(fetch.InputError) as caught:
            fetch.validate(bad)
        message = str(caught.exception)
        for fragment in ("sha256 must be", "url must use https", "must be a plain name", "duplicate id", "missing license"):
            self.assertIn(fragment, message)

    def test_milestone_selection(self):
        inputs = fetch.validate(fetch.load(INPUTS))
        m1 = {entry["id"] for entry in fetch.select(inputs, milestone="M1")}
        # M1 is the Windows-side toolchain: MinGW-w64 GCC and what building it needs.
        self.assertEqual(m1, {"binutils", "gcc", "mingw-w64", "mpfr", "mpc", "gmp"})
        self.assertNotIn("llvm-mingw", {e["id"] for e in inputs})
        self.assertIn("crossover-sources", {e["id"] for e in fetch.select(inputs, milestone="M2")})
        with self.assertRaises(fetch.InputError):
            fetch.select(inputs, only=["nope"])


class DownloadTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        self.source = self.folder / "source.bin"
        self.source.write_bytes(b"schnitzel" * 1000)
        self.dest = self.folder / "dest"
        self.dest.mkdir()
        self.log = []

    def fetch(self, entry):
        fetch.validate({"schemaVersion": 1, "inputs": [entry]}, allow_insecure=True)
        return fetch.download(entry, self.dest, retries=1, log=self.log.append, allow_insecure=True)

    def test_downloads_and_verifies(self):
        path = self.fetch(entry_for(self.source))
        self.assertEqual(path.read_bytes(), self.source.read_bytes())
        self.assertFalse(any(p.suffix == ".part" for p in self.dest.iterdir()))

    def test_rejects_a_wrong_checksum_and_keeps_nothing(self):
        entry = entry_for(self.source, sha256="0" * 64)
        with self.assertRaises(fetch.InputError) as caught:
            self.fetch(entry)
        self.assertIn("doesn't match its pin", str(caught.exception))
        self.assertEqual(list(self.dest.iterdir()), [])

    def test_rejects_a_wrong_size(self):
        with self.assertRaises(fetch.InputError):
            self.fetch(entry_for(self.source, size=1))
        self.assertEqual(list(self.dest.iterdir()), [])

    def test_keeps_a_valid_file_without_downloading(self):
        entry = entry_for(self.source)
        self.fetch(entry)
        self.source.unlink()  # Would fail if it tried to download again.
        self.fetch(entry)
        self.assertIn("already downloaded", self.log[-1])

    def test_replaces_a_damaged_file(self):
        entry = entry_for(self.source)
        (self.dest / entry["file"]).write_bytes(b"damaged")
        path = self.fetch(entry)
        self.assertEqual(path.read_bytes(), self.source.read_bytes())
        self.assertTrue(any("doesn't match" in line for line in self.log))

    def test_reports_an_unreachable_url(self):
        entry = entry_for(self.source, url=(self.folder / "missing.bin").as_uri())
        with self.assertRaises(fetch.InputError) as caught:
            self.fetch(entry)
        self.assertIn("couldn't download", str(caught.exception))


class MirrorTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp())
        self.source = self.folder / "source.bin"
        self.source.write_bytes(b"schnitzel" * 1000)
        self.mirrored = self.folder / "mirror" / "source.bin.out"
        self.mirrored.parent.mkdir()
        self.mirrored.write_bytes(self.source.read_bytes())
        self.dest = self.folder / "dest"
        self.dest.mkdir()
        self.log = []
        self.real_mirror_url = fetch.mirror_url
        fetch.mirror_url = lambda mirror, entry: (self.folder / "mirror" / entry["file"]).as_uri()

    def tearDown(self):
        fetch.mirror_url = self.real_mirror_url

    def fetch(self, entry):
        return fetch.download(entry, self.dest, retries=1, log=self.log.append, allow_insecure=True,
                              mirror={"repository": "o/r", "release": "sources"})

    def test_falls_back_when_the_original_is_gone(self):
        entry = entry_for(self.source, url=(self.folder / "gone.bin").as_uri())
        path = self.fetch(entry)
        self.assertEqual(path.read_bytes(), self.source.read_bytes())
        self.assertIn("from the mirror", self.log[-1])

    def test_falls_back_when_the_original_changed(self):
        changed = self.folder / "changed.bin"
        changed.write_bytes(b"different bytes")
        path = self.fetch(entry_for(self.source, url=changed.as_uri()))
        self.assertEqual(path.read_bytes(), self.source.read_bytes())
        self.assertTrue(any("trying the sources mirror" in line for line in self.log))

    def test_falls_back_when_the_original_stalls(self):
        # A server that accepts the connection and never answers.
        server = socket.socket()
        self.addCleanup(server.close)
        server.bind(("127.0.0.1", 0))
        server.listen()
        entry = entry_for(self.source, url=f"http://127.0.0.1:{server.getsockname()[1]}/file")
        started = time.monotonic()
        with mock.patch.object(fetch, "STALL_SECONDS", 2):
            path = self.fetch(entry)
        self.assertLess(time.monotonic() - started, 30)
        self.assertEqual(path.read_bytes(), self.source.read_bytes())
        self.assertIn("from the mirror", self.log[-1])

    def test_uses_the_original_when_it_works(self):
        self.mirrored.unlink()
        self.fetch(entry_for(self.source))
        self.assertNotIn("mirror", self.log[-1])

    def test_a_mirror_copy_must_match_the_pin_too(self):
        self.mirrored.write_bytes(b"tampered")
        entry = entry_for(self.source, url=(self.folder / "gone.bin").as_uri())
        with self.assertRaises(fetch.InputError) as caught:
            self.fetch(entry)
        self.assertIn("couldn't download", str(caught.exception))
        self.assertIn("doesn't match its pin", str(caught.exception))
        self.assertEqual(list(self.dest.iterdir()), [])

    def test_check_mirror(self):
        entry = entry_for(self.source)
        good = {"name": entry["file"], "size": entry["size"], "digest": "sha256:" + entry["sha256"]}
        self.assertEqual(fetch.check_mirror([entry], {"assets": [good]}), [])
        self.assertIn("isn't in the mirror", fetch.check_mirror([entry], {"assets": []})[0])
        bad = dict(good, digest="sha256:" + "0" * 64)
        self.assertIn("doesn't match its pin", fetch.check_mirror([entry], {"assets": [bad]})[0])
        self.assertIn("published", fetch.check_mirror([entry], {"draft": True, "assets": [good]})[0])

    def test_the_real_mirror_file_is_valid(self):
        mirror = fetch.load_mirror(INPUTS.parent / "mirror.json")
        self.assertEqual(self.real_mirror_url(mirror, {"file": "a.tar.gz"}),
                         f"https://github.com/{mirror['repository']}/releases/download/{mirror['release']}/a.tar.gz")


class CommandLineTests(unittest.TestCase):
    def test_check_mode_succeeds_on_the_real_file(self):
        self.assertEqual(fetch.main(["--check", "--inputs", str(INPUTS)]), 0)

    def test_check_mode_fails_on_a_broken_file(self):
        broken = Path(tempfile.mkdtemp()) / "inputs.json"
        broken.write_text(json.dumps({"schemaVersion": 1, "inputs": [{"id": "x"}]}))
        self.assertEqual(fetch.main(["--check", "--inputs", str(broken)]), 1)


if __name__ == "__main__":
    unittest.main()
