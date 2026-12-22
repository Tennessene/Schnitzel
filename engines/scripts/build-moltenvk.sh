#!/bin/bash
#
# build-moltenvk.sh: builds CodeWeavers' MoltenVK (milestone M3). Needs Xcode.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# Usage: engines/scripts/build-moltenvk.sh INPUTS_DIR OUTPUT_DIR
#   Installs OUTPUT_DIR/moltenvk/lib/libMoltenVK.dylib (x86_64), its licenses, and
#   OUTPUT_DIR/moltenvk/revisions.txt (the commit of every dependency it was built with).
#   It has its own folder so CI can cache it apart from the unix libraries.
#
# CodeWeavers changed MoltenVK and the copy of SPIRV-Cross next to it (External/SPIRV-Cross),
# so that copy is used instead of fetching SPIRV-Cross. The other repositories MoltenVK's
# fetchDependencies script would clone from GitHub are restored first, at the exact commits
# it asks for, from the bundles pinned in engines/moltenvk-deps.json. The script then finds
# every commit, and Git isn't allowed to use the network.

source "$(dirname "$0")/common.sh"

inputs="${1:?usage: build-moltenvk.sh INPUTS_DIR OUTPUT_DIR}"
output="${2:?usage: build-moltenvk.sh INPUTS_DIR OUTPUT_DIR}"
mkdir -p "$output"
inputs="$(cd "$inputs" && pwd)"
output="$(cd "$output" && pwd)"
prefix="$output/moltenvk"
work="$output/work-moltenvk"
rm -rf "$work" "$prefix"
mkdir -p "$prefix/lib" "$prefix/licenses" "$work"

command -v xcodebuild > /dev/null || { echo "error: MoltenVK needs Xcode (xcodebuild)" >&2; exit 1; }
xcodebuild -version | awk 'NR==1'

step "Unpack CodeWeavers' MoltenVK"
unpack_crossover "$inputs" moltenvk "$work/moltenvk"
# fetchDependencies deletes External/SPIRV-Cross before linking the given folder there,
# so CodeWeavers' copy is moved out of the way first.
mv "$work/moltenvk/External/SPIRV-Cross" "$work/spirv-cross-codeweavers"
echo "SPIRV-Cross: CodeWeavers' copy (drop revision $(cat "$work/moltenvk/ExternalRevisions/SPIRV-Cross_repo_revision"))"

step "Apply Schnitzel's patches to SPIRV-Cross"
for patch in "$ENGINE_REPO"/engines/patches/moltenvk/*.patch; do
    (cd "$work/spirv-cross-codeweavers" && patch -p1 --forward --batch --quiet < "$patch") \
        || { echo "error: $(basename "$patch") doesn't apply" >&2; exit 1; }
    echo "ok      $(basename "$patch")"
done

step "Restore MoltenVK's other dependencies"
deps_json="$ENGINE_REPO/engines/moltenvk-deps.json"
python3 "$ENGINE_REPO/engines/scripts/fetch.py" --inputs "$deps_json" --dest "$inputs"
# One line per repository: file, path in MoltenVK's folder, origin, commit, tag (or "-").
# In the file's order, which puts glslang before the repositories inside it.
python3 -I -c 'import json, sys
for e in json.load(open(sys.argv[1]))["inputs"]:
    print(e["file"], e["path"], e["origin"], e["commit"], e.get("tag", "-"))' "$deps_json" > "$work/deps.txt"
while read -r file path origin commit tag; do
    repo="$work/moltenvk/$path"
    mkdir -p "$repo"
    git init -q "$repo"
    # The bundle holds one commit without its history, which Git must be told.
    echo "$commit" > "$repo/.git/shallow"
    git -C "$repo" fetch -q "$inputs/$file" refs/heads/pinned
    found="$(git -C "$repo" rev-parse FETCH_HEAD)"
    [[ "$found" == "$commit" ]] || { echo "error: $file holds commit $found, not $commit" >&2; exit 1; }
    git -C "$repo" checkout -q --detach "$commit"
    git -C "$repo" remote add origin "$origin"
    [[ "$tag" == "-" ]] || git -C "$repo" update-ref "refs/tags/$tag" "$commit"
    echo "restored $path at $commit"
done < "$work/deps.txt"

step "Build MoltenVK's other dependencies"
# GIT_ALLOW_PROTOCOL: anything the script still wants to fetch is an error, not a download.
(cd "$work/moltenvk" && GIT_ALLOW_PROTOCOL=file ./fetchDependencies --macos --spirv-cross-root "$work/spirv-cross-codeweavers")

# Record what was used, for BUILDINFO.json, and check that the script changed no commit.
echo "SPIRV-Cross codeweavers-copy $(cat "$work/moltenvk/ExternalRevisions/SPIRV-Cross_repo_revision")" > "$work/revisions.txt"
while read -r file path origin commit tag; do
    found="$(git -C "$work/moltenvk/$path" rev-parse HEAD)"
    [[ "$found" == "$commit" ]] || { echo "error: fetchDependencies left $path at $found, not $commit" >&2; exit 1; }
    echo "${path#External/} $origin $commit" >> "$work/revisions.txt"
done < "$work/deps.txt"
cat "$work/revisions.txt"

step "Build MoltenVK"
# Unset the compiler flags meant for the autotools builds; Xcode sets its own.
(cd "$work/moltenvk" && env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CC -u CXX \
    make macos MVK_CONFIG_LOG_LEVEL=1)

built="$work/moltenvk/Package/Release/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib"
[[ -f "$built" ]] || built="$(find "$work/moltenvk/Package" -name libMoltenVK.dylib -path '*macOS*' | awk 'NR==1')"
[[ -f "$built" ]] || { echo "error: libMoltenVK.dylib wasn't built" >&2; exit 1; }

lipo "$built" -thin x86_64 -output "$prefix/lib/libMoltenVK.dylib" 2>/dev/null || cp "$built" "$prefix/lib/libMoltenVK.dylib"
# Wine's configure records the file name after the last "/" and dlopens libMoltenVK.dylib.
install_name_tool -id "@rpath/libMoltenVK.dylib" "$prefix/lib/libMoltenVK.dylib"
codesign --force --sign - "$prefix/lib/libMoltenVK.dylib"  # install_name_tool breaks the signature.
cp "$work/moltenvk/LICENSE" "$prefix/licenses/MoltenVK-LICENSE"
cp "$work/spirv-cross-codeweavers/LICENSE" "$prefix/licenses/SPIRV-Cross-LICENSE"
# The dependencies whose code MoltenVK's build compiles in or includes (the rest are for its
# demos and glslang's tests).
external="$work/moltenvk/External"
cp "$external/cereal/LICENSE" "$prefix/licenses/cereal-LICENSE"
cp "$external/Vulkan-Headers/LICENSE.md" "$prefix/licenses/Vulkan-Headers-LICENSE.md"
cp "$external/glslang/LICENSE.txt" "$prefix/licenses/glslang-LICENSE.txt"
cp "$external/glslang/External/spirv-tools/LICENSE" "$prefix/licenses/SPIRV-Tools-LICENSE"
cp "$external/glslang/External/spirv-tools/external/spirv-headers/LICENSE" "$prefix/licenses/SPIRV-Headers-LICENSE"
cp "$work/revisions.txt" "$prefix/revisions.txt"

step "Check MoltenVK"
archs="$(lipo -archs "$prefix/lib/libMoltenVK.dylib")"
[[ "$archs" == "x86_64" ]] || { echo "error: libMoltenVK.dylib is '$archs', not x86_64" >&2; exit 1; }
if otool -L "$prefix/lib/libMoltenVK.dylib" | tail -n +3 | awk '{print $1}' | grep -vE '^(/usr/lib|/System/Library)/'; then
    echo "error: libMoltenVK.dylib links to libraries outside the system" >&2
    exit 1
fi
symbols="$(nm -gU "$prefix/lib/libMoltenVK.dylib")"
grep -q ' _vkGetInstanceProcAddr$' <<< "$symbols" \
    || { echo "error: libMoltenVK.dylib doesn't export vkGetInstanceProcAddr" >&2; exit 1; }
version="$(grep -E '#define MVK_VERSION_(MAJOR|MINOR|PATCH) ' "$work/moltenvk/MoltenVK/MoltenVK/API/mvk_private_api.h" | awk '{print $3}' | paste -sd. -)" || version="unknown"
echo "ok      libMoltenVK.dylib $version (CodeWeavers), $archs"
summary "- MoltenVK: $version (CodeWeavers' copy), x86_64"
rm -rf "$work"
