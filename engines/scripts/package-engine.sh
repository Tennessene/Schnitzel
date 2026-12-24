#!/bin/bash
#
# package-engine.sh: packages the built Wine and its libraries into the engine archive (M4).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: engines/scripts/package-engine.sh INPUTS_DIR OUTPUT_DIR VERSION
#   Needs OUTPUT_DIR/wine (build-wine.sh), OUTPUT_DIR/deps, OUTPUT_DIR/moltenvk and
#   OUTPUT_DIR/x87sidecar (build-x87sidecar.sh).
#   VERSION is <CrossOver version>-<build>, for example 26.3.0-1.
#   Writes OUTPUT_DIR/dist/schnitzel-engine-VERSION.tar.xz and its .sha256 file.
#
# Layout of the archive (one top folder, named like the archive):
#   bin/              wine, wineserver and Wine's own programs (no developer tools), and
#                     cabextract for Winetricks, as CrossOver ships it, and x87sidecar
#   lib/              FreeType, GnuTLS, GMP, SDL2, libinotify and MoltenVK
#   lib/wine/         Wine's unix and Windows-side modules (no import libraries)
#   share/wine/       wine.inf, NLS files and fonts
#   LICENSES/         every license that applies to what is in the archive
#   BUILDINFO.json    every input with its SHA-256, the commit, toolchain and runner
#   SOURCE.md         where the exact source of every part is (LGPL)
#   version           the engine version, read by Schnitzel

source "$(dirname "$0")/common.sh"

inputs="${1:?usage: package-engine.sh INPUTS_DIR OUTPUT_DIR VERSION}"
output="$(cd "${2:?usage: package-engine.sh INPUTS_DIR OUTPUT_DIR VERSION}" && pwd)"
version="${3:?usage: package-engine.sh INPUTS_DIR OUTPUT_DIR VERSION}"
inputs="$(cd "$inputs" && pwd)"
[[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?-[0-9A-Za-z.]+$ ]] || { echo "error: version '$version' isn't <CrossOver version>-<build>" >&2; exit 1; }
[[ "${version%%-*}" == "$(input_field crossover-sources version)" ]] \
    || { echo "error: version $version doesn't match the CrossOver drop $(input_field crossover-sources version)" >&2; exit 1; }

name="schnitzel-engine-$version"
wine="$output/wine"
deps="$output/deps"
moltenvk="$output/moltenvk"
gstreamer="$output/gstreamer"
x87sidecar="$output/x87sidecar"
for folder in "$wine/bin" "$wine/lib/wine" "$deps/lib" "$moltenvk/lib" "$gstreamer/lib/gstreamer-1.0" "$x87sidecar/bin"; do
    [[ -d "$folder" ]] || { echo "error: $folder is missing; build first" >&2; exit 1; }
done
stage="$output/package/$name"
dist="$output/dist"
rm -rf "$output/package" "$dist"
mkdir -p "$stage" "$dist"

step "Copy Wine"
# cp -a keeps symlinks and permissions.
cp -a "$wine/bin" "$stage/bin"
mkdir -p "$stage/lib" "$stage/share"
cp -a "$wine/lib/wine" "$stage/lib/wine"
cp -a "$wine/share/wine" "$stage/share/wine"
# vkd3d isn't built by Wine, so its DLLs lack Wine's builtin marker (the text "Wine builtin
# DLL" at offset 0x40). Without it wineboot doesn't copy them into the prefix and the loader
# doesn't find them, so wined3d.dll and every Direct3D DLL would fail to load. Wine's own
# tool adds it; CrossOver's vkd3d DLLs carry the same marker.
"$wine/bin/winebuild" --builtin "$stage"/lib/wine/*-windows/libvkd3d*.dll
# Developer tools and import libraries aren't needed to run programs.
for tool in function_grep.pl widl winebuild winecpp winedump wineg++ winegcc winemaker wmc wrc; do
    rm -f "$stage/bin/$tool"
done
find "$stage/lib/wine" -name '*.a' -delete

cp -a "$deps/bin/cabextract" "$stage/bin/cabextract"
cp -a "$x87sidecar/bin/x87sidecar" "$stage/bin/x87sidecar"

step "Copy the libraries"
# Only the shared libraries; headers, static archives and pkg-config files stay behind.
find "$deps/lib" "$moltenvk/lib" "$gstreamer/lib" -maxdepth 1 -name '*.dylib' -exec cp -a {} "$stage/lib/" \;
# GStreamer finds its plugins in gstreamer-1.0 next to libgstreamer (as in CrossOver's lib64).
mkdir -p "$stage/lib/gstreamer-1.0"
cp -a "$gstreamer/lib/gstreamer-1.0/"*.dylib "$stage/lib/gstreamer-1.0/"
ls -l "$stage/lib" | grep -v '^total'

step "Make the package self-contained and re-sign it"
python3 -I "$ENGINE_REPO/engines/scripts/macho.py" fix "$stage"

step "Licenses"
licenses="$stage/LICENSES"
mkdir -p "$licenses"
cp "$wine/COPYING.LIB" "$licenses/Wine-COPYING.LIB"
cp "$wine/LICENSE" "$licenses/Wine-LICENSE"
cp "$wine/AUTHORS" "$licenses/Wine-AUTHORS"
# CodeWeavers' vkd3d (lib/wine/*-windows/libvkd3d*.dll, LGPL-2.1-or-later), from build-vkd3d.sh.
cp "$wine/COPYING.vkd3d" "$licenses/vkd3d-COPYING"
cp "$deps/licenses/"* "$licenses/"
cp "$moltenvk/licenses/"* "$licenses/"
cp "$gstreamer/licenses/"* "$licenses/"
cp "$x87sidecar/licenses/"* "$licenses/"
# Wine's Windows-side modules are built with MinGW-w64 GCC and contain parts of its runtime
# (libgcc, under the GCC Runtime Library Exception; MinGW-w64 runtime pieces).
toolchain="$output/mingw-gcc-x86_64"
[[ -d "$toolchain/licenses" ]] || { echo "error: $toolchain/licenses is missing; build the toolchain first" >&2; exit 1; }
cp "$toolchain/licenses/"* "$licenses/"
ls "$licenses"

step "BUILDINFO.json and SOURCE.md"
commit="${GITHUB_SHA:-$(git -C "$ENGINE_REPO" rev-parse HEAD)}"
repository="${GITHUB_REPOSITORY:-Tennessene/Schnitzel}"
printf '%s\n' "$version" > "$stage/version"
python3 -I - "$ENGINE_INPUTS_JSON" "$stage" "$version" "$commit" "$repository" "$moltenvk/revisions.txt" "$ENGINE_REPO/engines/moltenvk-deps.json" "$ENGINE_REPO/engines/build-tools.json" "$wine/configure-args.txt" "$wine/wine-version.txt" "$wine/patches.txt" <<'PY'
import datetime, glob, hashlib, json, os, platform, subprocess, sys
inputs_json, stage, version, commit, repository, revisions, moltenvk_json, tools_json, configure_args_file, wine_version_file, patches_file = sys.argv[1:]
patches = [["wine/" + p[0], p[1]] for p in (line.split(" ") for line in open(patches_file).read().splitlines() if line.strip())]
# GLib's, GCC's (the Windows-side compiler) and MoltenVK's, from the checkout: the build scripts apply all
# of them, and they are in the cache keys.
for part in ("glib", "gcc", "moltenvk"):
    for path in sorted(glob.glob(os.path.join(os.path.dirname(inputs_json), f"patches/{part}/*.patch"))):
        patches.append([f"{part}/{os.path.basename(path)}", hashlib.sha256(open(path, "rb").read()).hexdigest()])

def out(*args):
    try:
        return subprocess.run(args, capture_output=True, text=True).stdout.strip().splitlines()[0]
    except Exception:
        return "unknown"

inputs = json.load(open(inputs_json))["inputs"]
used = [i for i in inputs if i["id"] not in ("dxmt", "dxmt-license")]
moltenvk_deps = [line.split(" ") for line in open(revisions).read().splitlines() if line.strip()]
# What MoltenVK was really built with (revisions.txt) must be what is pinned and released.
bundles = json.load(open(moltenvk_json))["inputs"]
pinned = {(b["origin"], b["commit"]) for b in bundles}
built = {(d[1], d[2]) for d in moltenvk_deps if len(d) == 3 and d[1] != "codeweavers-copy"}
if built != pinned:
    sys.exit(f"error: MoltenVK was built with {sorted(built)}, but moltenvk-deps.json pins {sorted(pinned)}")
tools = json.load(open(tools_json))["inputs"]
configure_args = open(configure_args_file).read().split("\n")
configure_args = [a for a in configure_args if a]
info = {
    "schemaVersion": 1,
    "name": "Schnitzel engine",
    "version": version,
    "description": "Wine built from CodeWeavers' CrossOver source drop for Schnitzel",
    "wine": open(wine_version_file).read().strip().replace("Wine version ", ""),
    "repository": f"https://github.com/{repository}",
    "commit": commit,
    "buildScripts": f"https://github.com/{repository}/tree/{commit}/engines",
    "builtAt": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "runner": {
        "image": os.environ.get("ImageOS", "local"),
        "imageVersion": os.environ.get("ImageVersion", "local"),
        "macOS": platform.mac_ver()[0],
        "machine": platform.machine(),
    },
    "toolchain": {
        "xcode": out("xcodebuild", "-version"),
        "clang": out("clang", "--version"),
        "windowsCompiler": "MinGW-w64 GCC " + next(i["version"] for i in inputs if i["id"] == "gcc")
            + ", binutils " + next(i["version"] for i in inputs if i["id"] == "binutils")
            + ", MinGW-w64 " + next(i["version"] for i in inputs if i["id"] == "mingw-w64"),
        "deploymentTarget": os.environ.get("MACOSX_DEPLOYMENT_TARGET"),
    },
    "architecture": "x86_64 (runs under Rosetta 2 on Apple Silicon; bin/x87sidecar is arm64); WoW64: 32-bit and 64-bit Windows programs",
    "features": {
        "msync": "compiled in; turned on with WINEMSYNC=1 for every Wine process and wineserver",
        "d3dmetalHooks": "Wine's side only; Apple's D3DMetal is never included",
        "gstreamer": "GLib 2.78.0 and GStreamer 1.24.4 with CrossOver's plugin set (lib/gstreamer-1.0)",
        "x87": "faster x87 for the 32-bit programs in SCHNITZEL_FAST_X87_PROGRAMS (patch 0020, x87sidecar)",
        "vkd3d": "CodeWeavers' snapshot as libvkd3d-*.dll in lib/wine/<arch>-windows, linked by wined3d",
    },
    "configure": configure_args,
    "inputs": [{k: i[k] for k in ("id", "name", "version", "url", "sha256", "license")} for i in used],
    "moltenvkDependencies": [{k: b[k] for k in ("name", "origin", "commit", "file", "sha256", "license")} for b in bundles],
    "buildTools": [{k: t[k] for k in ("id", "version", "url", "sha256")} for t in tools],
    "patches": [
        {"file": p[0], "sha256": p[1], "source": f"https://github.com/{repository}/blob/{commit}/engines/patches/{p[0]}"}
        for p in patches
    ],
}
json.dump(info, open(os.path.join(stage, "BUILDINFO.json"), "w"), indent=2)
open(os.path.join(stage, "BUILDINFO.json"), "a").write("\n")

cx = next(i for i in inputs if i["id"] == "crossover-sources")
lines = [
    f"# Source of Schnitzel engine {version}",
    "",
    "This engine is Wine built from CodeWeavers' Wine source (as published in the CrossOver",
    "source drop) by Schnitzel's open build scripts, with the Schnitzel patches listed below.",
    "",
    "## Build scripts",
    "",
    f"- {info['buildScripts']} (commit `{commit}`)",
    "",
    "## Sources, with SHA-256",
    "",
    "Every file below is also attached to the GitHub release this engine was published in,",
    "so the exact source stays available even if an upstream link changes.",
    "",
]
for i in used:
    lines.append(f"- **{i['name']} {i['version']}** ({i['license']}): {i['url']}")
    lines.append(f"  - SHA-256 `{i['sha256']}`")
    for p in i.get("provides", []):
        lines.append(f"  - `{p['path']}`: {p['component']} (upstream {p['upstreamVersion']})")
lines += ["", "## Schnitzel's patches to Wine, GLib, GCC and MoltenVK", ""]
if not patches:
    lines.append("- none")
for p in patches:
    lines.append(f"- `{p[0]}` (SHA-256 `{p[1]}`): https://github.com/{repository}/blob/{commit}/engines/patches/{p[0]}")
lines += ["", "## MoltenVK's dependencies", "",
          "Git bundles of one commit each, also attached to the release.", ""]
for d in moltenvk_deps:
    if len(d) == 2 or (len(d) == 3 and d[1] == "codeweavers-copy"):
        lines.append(f"- {d[0]}: CodeWeavers' copy in the CrossOver drop (revision `{d[-1]}`)")
for b in bundles:
    lines.append(f"- **{b['name']}** ({b['license']}): {b['origin']} at `{b['commit']}`")
    lines.append(f"  - `{b['file']}`, SHA-256 `{b['sha256']}`")
lines.append("")
open(os.path.join(stage, "SOURCE.md"), "w").write("\n".join(lines))
PY
sed -n 1,40p "$stage/BUILDINFO.json"

step "Check the package"
"$ENGINE_REPO/engines/scripts/check-engine.sh" "$stage"

step "Archive"
archive="$dist/$name.tar.xz"
# Reproducible ordering and ownership; xz with all CPUs.
if command -v xz > /dev/null; then
    (cd "$output/package" && COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -cf - "$name" | xz -T0 -9 > "$archive")
else
    (cd "$output/package" && COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -cJf "$archive" "$name")
fi
(cd "$dist" && shasum -a 256 "$name.tar.xz" > "$name.tar.xz.sha256")
cat "$dist/$name.tar.xz.sha256"
size="$(du -h "$archive" | awk '{print $1}')"
echo "packaged $name ($size)"
summary "- Engine archive: \`$name.tar.xz\` ($size), SHA-256 \`$(awk '{print $1}' "$dist/$name.tar.xz.sha256")\`"
