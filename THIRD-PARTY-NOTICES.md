# Third-party notices

Schnitzel's own code is free software under the [GNU GPL v3.0](LICENSE) or later. The parts
below are other people's and keep their own licenses.

## Included in the app

### Apple's D3DMetal (proprietary, not covered by the GPL)

D3DMetal 3.0, from Apple's [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/).
Copyright Apple Inc. All rights reserved.

- **License:** Apple's "Software License Agreement for Game Porting Toolkit". The app includes it
  unchanged as `Contents/Resources/D3DMetal/3.0/License.rtf`, next to Apple's
  `Acknowledgements.rtf`.
- **Non-commercial only.** Apple allows passing it on "solely for non-commercial purposes".
  Anyone who sells Schnitzel, or ships it as part of something commercial, must leave D3DMetal out.
- **Unchanged.** It comes from Apple's own download, copied file by file and checked against
  [scripts/d3dmetal/3.0.sha256](scripts/d3dmetal/3.0.sha256).
- **Separate.** It sits next to Schnitzel in the app. Schnitzel's code doesn't link to it; only
  Wine loads it, when a Pfanne uses it. Delete `Contents/Resources/D3DMetal`, or build without
  running `scripts/fetch-d3dmetal.sh`, and Schnitzel works without it.
- It isn't in this repository or in Schnitzel's engine releases.

### Winetricks

LGPL-2.1-or-later, unchanged. See [Resources/winetricks](Resources/winetricks).

### Whisky's WhiskyKit

GPL-3.0, parts reused and changed. The files keep their original copyright headers.

## Downloaded when you ask for them

Wine (LGPL-2.1-or-later) and the libraries in Schnitzel's engine, DXVK (zlib) and DXMT. The engine
and Schnitzel's DXVK carry their licenses with them; DXMT's are in [LICENSES](LICENSES/README.md).
