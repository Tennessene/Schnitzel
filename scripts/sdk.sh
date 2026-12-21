# Sourced by the build scripts: picks an SDK the Command Line Tools can build SwiftUI with.
#
# This file is part of Schnitzel, licensed under the GNU General Public License v3.0 or later.
#
# From version 27 on, SwiftUI's @State is a macro whose plugin only comes with full Xcode. The
# Command Line Tools 27.3 (December 2026) still bring the 26 SDK, which needs no plugin and which
# the app's look was made with. Used unless SDKROOT is already set or Xcode is selected.
if [[ -z "${SDKROOT:-}" && "$(xcode-select -p)" == *CommandLineTools* \
    && "$(xcrun --show-sdk-version 2>/dev/null | cut -d. -f1)" -ge 27 ]]; then
    for sdk in "$(xcode-select -p)"/SDKs/MacOSX26.*.sdk; do
        if [[ -d "$sdk" ]]; then export SDKROOT="$sdk"; fi
    done
    [[ -n "${SDKROOT:-}" ]] || {
        echo "error: these Command Line Tools can't build SwiftUI apps and have no macOS 26 SDK. Install Xcode and select it: sudo xcode-select -s /Applications/Xcode.app" >&2
        exit 1
    }
fi
