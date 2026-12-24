#!/usr/bin/env python3
#
# release-notes.py: writes the notes for a Schnitzel engine release (M5).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: release-notes.py BUILDINFO_JSON SHA256SUMS RUN_URL > notes.md
#   BUILDINFO_JSON  the BUILDINFO.json from the engine archive
#   SHA256SUMS      the checksum file attached to the release
#   RUN_URL         the GitHub Actions run that built and checked the engine

import json
import sys


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: release-notes.py BUILDINFO_JSON SHA256SUMS RUN_URL")
    info = json.load(open(sys.argv[1]))
    sums = [line.split() for line in open(sys.argv[2]).read().splitlines() if line.strip()]
    run_url = sys.argv[3]
    version = info["version"]
    wine = next(i for i in info["inputs"] if i["id"] == "crossover-sources")
    wine_upstream = info["wine"]

    out = []
    w = out.append
    w(f"Schnitzel engine **{version}**: Wine {wine_upstream} built from CodeWeavers' Wine source "
      f"(CrossOver {wine['version']} source drop) by this repository's open build scripts.")
    w("")
    w("Schnitzel recommends the newest published version of this engine. Each one is published only "
      "after it has been tested on an Apple Silicon Mac.")
    w("")
    w("## What's in it")
    w("")
    w("- Wine with CodeWeavers' changes: **MSync** (turned on with `WINEMSYNC=1`, which Schnitzel sets for "
      "the default Sync setting), the **Mac driver hooks D3DMetal uses**, and CodeWeavers' Mac fixes.")
    w("- **32-bit and 64-bit** Windows programs (WoW64). x86_64 only: on Apple Silicon it runs under Rosetta 2.")
    w("- **Faster math for old 32-bit games:** [x87sidecar](https://github.com/athei/x87sidecar) (MIT) replaces "
      "Rosetta's slow x87 calculations while such a game runs. Schnitzel turns it on; every game's page can turn it off.")
    w("- Its own runtime libraries: FreeType, GnuTLS (CodeWeavers' copy), GMP, SDL2, libinotify and "
      "MoltenVK (CodeWeavers' copy). Pfannen using it don't need the separate runtime-libraries component.")
    w("- **GStreamer** for game videos: GLib 2.78.0 and GStreamer 1.24.4 with the same plugins CrossOver ships "
      "(H.264 and HEVC are decoded by macOS's VideoToolbox; no other video codecs are included).")
    w("- **vkd3d**: CodeWeavers' newer copy as separate DLLs, which WineD3D uses for its shaders, as in CrossOver.")
    w("- **DXVK** 1.10.3 (CodeWeavers' copy) as its own archive, `schnitzel-dxvk-<version>.tar.xz`, "
      "installed in Schnitzel's Components window.")
    w("- **No D3DMetal.** It is Apple's and comes with the Schnitzel app, unchanged and under Apple's license, "
      "not with this engine. Other versions can be imported from Apple's Game Porting Toolkit in Schnitzel "
      "under Components.")
    w("")
    w("## Checks this build passed")
    w("")
    w("- Package check: the Wine loader's memory layout, every library link stays inside the engine, "
      "everything ad-hoc signed, no D3DMetal, CodeWeavers' MSync and D3DMetal support compiled in.")
    w("- Prefix check on an Intel Mac and on an Apple Silicon Mac (Rosetta 2): `wineboot` creates a "
      "complete prefix with MSync running, `winecfg`, `cmd` and `reg` work, and a 32-bit and a 64-bit "
      "test program run with the expected output. Every Direct3D DLL loads and GStreamer starts, in "
      "32-bit and 64-bit. These checks don't draw anything or play a video.")
    w(f"- Build and checks: {run_url}")
    w("")
    w("## Files")
    w("")
    w("| File | SHA-256 |")
    w("|---|---|")
    for digest, name in sums:
        w(f"| `{name.lstrip('*')}` | `{digest}` |")
    w("")
    w("Schnitzel installs two of these files: the engine archive and the DXVK archive. `SHA256SUMS` "
      "holds the checksums; the others are the exact sources both were built from (Wine, GnuTLS, GLib "
      "and GStreamer are LGPL; see `SOURCE.md` and `LICENSES/` inside the engine archive).")
    w("")
    w("## Built from")
    w("")
    w("| Input | Version | License | SHA-256 |")
    w("|---|---|---|---|")
    for i in info["inputs"]:
        w(f"| [{i['name']}]({i['url']}) | {i['version']} | {i['license']} | `{i['sha256'][:16]}…` |")
    w("")
    w(f"Build scripts: {info['buildScripts']}. Toolchain: {info['toolchain']['xcode'].strip()}, "
      f"{info['toolchain']['windowsCompiler']} (like CrossOver), macOS {info['toolchain']['deploymentTarget']} or newer. "
      f"Runner: {info['runner']['image']} {info['runner']['imageVersion']}. Schnitzel patches: "
      f"{'none' if not info['patches'] else ', '.join(p['file'] for p in info['patches'])}.")
    w("")
    w("\"CrossOver\" is a trademark of CodeWeavers. This engine is not made or endorsed by CodeWeavers.")
    print("\n".join(out))


if __name__ == "__main__":
    main()
