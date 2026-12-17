#!/bin/bash
#
# meson-tools.sh: the pinned Meson and Ninja, for the build scripts that use them (DXVK,
# GStreamer). Sourced after common.sh, not run. Kept out of common.sh, whose contents are part
# of the cached toolchain's key: changing it would rebuild both MinGW toolchains (about an hour).
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.

# build_meson_tools INPUTS_DIR WORK: builds the pinned Ninja and sets up the pinned Meson
# (pure Python, run from its source) in WORK/tools/bin, and puts that folder first in PATH.
build_meson_tools() {
    local inputs="$1" work="$2"
    mkdir -p "$work/tools/bin"
    unpack "$(input_archive "$inputs" ninja)" "$work/ninja"
    (cd "$work/ninja" && python3 configure.py --bootstrap > "$work/ninja.log" 2>&1) \
        || { tail -30 "$work/ninja.log" >&2; return 1; }
    cp "$work/ninja/ninja" "$work/tools/bin/"
    unpack "$(input_archive "$inputs" meson)" "$work/meson"
    printf '#!/bin/sh\nexec python3 "%s/meson.py" "$@"\n' "$work/meson" > "$work/tools/bin/meson"
    chmod +x "$work/tools/bin/meson"
    export PATH="$work/tools/bin:$PATH"
    echo "Ninja $(ninja --version), Meson $(meson --version)"
}
