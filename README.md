<p align="center">
  <img src="Resources/AppIcon-1024.png" width="160" alt="Schnitzel app icon: an illustration of breaded schnitzels, a grilled lemon slice, parsley and capers in a pan">
</p>

# Schnitzel

*Windows games, pounded flat for your Mac.*

Schnitzel is a free, open-source Mac app for running Windows games with Wine. Each game setup lives in a **Pfanne** (plural **Pfannen**): a self-contained Windows environment with its own settings, Wine engine version and graphics layer.

> [!NOTE]
> Schnitzel is in early development. It runs Steam, the Rockstar Games Launcher and GTA V Legacy on Apple Silicon, with its own Wine engine built from CodeWeavers' open source. Game presets, graphics chosen per game and a component updater are in. See [SCHNITZEL_PLAN.md](SCHNITZEL_PLAN.md) for where it stands and what's next.

## Download

**[Schnitzel 0.1.1](https://github.com/Tennessene/Schnitzel/releases/tag/v0.1.1)** is the newest test version. macOS blocks it the first time; that page says how to open it. The `engine-*` releases are Wine engines, which the app downloads itself.

## Using Schnitzel

- **Sidebar:** your Pfannen, each with its installed games and programs under it. Components and Install are at the bottom.
- **Install:** install a program from its installer into a new or an existing Pfanne, or choose a game preset, which sets everything up.
- **Components:** download Schnitzel's Wine engine, DXVK and DXMT, and import D3DMetal or LegacyMetal. New Pfannen use the versions marked Recommended.
- **A Pfanne's page:** launch its programs and change its settings: graphics (Auto, D3DMetal, DXMT, DXVK or WineD3D), sync method, Windows version, High Resolution Mode, Force VSync, DLSS, the Metal HUD and component versions (with Roll Back). The toolbar opens its C: drive and its log, and stops what runs in it.
- **A program's page:** a big Launch button and that program's settings: its graphics, and Faster math for 32-bit games. Steam games show Steam's own artwork.

## Requirements

- An Apple Silicon Mac with macOS 14 Sonoma or later.
- Rosetta 2, which Wine needs to run Windows programs:
  ```
  /usr/sbin/softwareupdate --install-rosetta --agree-to-license
  ```

## Building

You need the Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not required.

```
scripts/build-app.sh
open build/Schnitzel.app
```

`scripts/build-app.sh debug` makes a debug build. The app is signed ad hoc, so macOS asks again for permissions (such as the microphone) after each build.

Run the tests with:

```
scripts/test.sh
```

To also check that every download source still lists versions on GitHub (needs internet):

```
SCHNITZEL_NETWORK_TESTS=1 scripts/test.sh
```

Schnitzel's Wine engine and DXVK are built by GitHub Actions from CodeWeavers' source and published as `engine-*` releases of this repository; how is in [engines/](engines/) and [docs/engine.md](docs/engine.md).

The app icon is an original illustration drawn in code. After changing [scripts/make-icon.swift](scripts/make-icon.swift), run `swift scripts/make-icon.swift` to regenerate `Resources/AppIcon.icns`.

## Graphics backends

On **Auto**, the default, Schnitzel looks at each game's files and picks:

| The game uses | It gets | |
|---|---|---|
| DirectX 1 to 9, DirectDraw, 3dfx Glide | **LegacyMetal** | Straight to Metal. [A project of its own](https://github.com/Tennessene/LegacyMetal), still early; import it in Components. |
| DirectX 10 or 11 | **DXMT** | Straight to Metal, open source. |
| DirectX 12, or both 11 and 12 | **D3DMetal** | Apple's, straight to Metal. |

Two more are **fallbacks**, for when one of these isn't installed or a game has trouble with it: **DXVK** (DirectX 9 to 11 through Vulkan and MoltenVK) and **WineD3D** (Wine's own, works with the most programs, slowest for games).

You can choose something else on a game's page, or for a whole Pfanne.

## D3DMetal

The app comes with D3DMetal 3.0 from Apple's [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/), unchanged. Schnitzel asks once whether you accept Apple's license; you can also use Schnitzel without it. It needs macOS 15 or later. Other versions, such as betas, can be imported under Components.

**License:** D3DMetal is Apple's proprietary software, not covered by Schnitzel's GPL. Apple allows passing it on for **non-commercial purposes only**. So Schnitzel is and stays free, and anyone who uses it commercially must leave D3DMetal out. See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

It isn't in this repository. To build an app that includes it, download the toolkit from Apple (free Apple ID required) and run:

```
scripts/fetch-d3dmetal.sh ~/Downloads/Game_Porting_Toolkit_3.0.dmg
scripts/build-app.sh
```

`scripts/package-app.sh` makes a zip for download.

## Credits

Schnitzel builds on the work of these projects and people:

- [Sikarugir](https://github.com/Sikarugir-App/Sikarugir), the successor to Kegworks and Wineskin. This repository started as a fork of its public repository.
- [Kegworks](https://github.com/Sikarugir-App/Sikarugir) and [Wineskin](https://github.com/vitor251093/wineskin): doh123 created Wineskin, and [VitorMM](https://github.com/vitor251093) modernized it and wrote Sikarugir-App. [PaulTheTall](https://www.paulthetall.com/) provided constant test data and bug finding.
- [Whisky](https://github.com/Whisky-App/Whisky) by Isaac Marovitz and contributors. Parts of WhiskyKit are reused in Schnitzel under the GPL-3.0; those files keep their original copyright headers and note Schnitzel's changes.
- [Wine](https://www.winehq.org), which does the actual work of running Windows programs.
- [CodeWeavers](https://www.codeweavers.com), whose open-source Wine, DXVK, MoltenVK and vkd3d changes Schnitzel's own engine is built from. They also sponsor and write much of Wine. CrossOver is their trademark.
- [Alloy](https://github.com/FlakeIdea/alloy) by Flake, a Mac app for Windows games. Ten of its fixes for Wine are in Schnitzel's engine; each patch says so.
- [x87sidecar](https://github.com/athei/x87sidecar), which speeds up the math of old 32-bit games under Rosetta.
- [Gcenx](https://github.com/Gcenx), who maintains the Wine builds for macOS, DXVK-macOS and much more.

Schnitzel is not affiliated with or endorsed by any of these projects.

## License

Schnitzel is free software under the [GNU General Public License v3.0](LICENSE), or (at your option) any later version.

Third-party components keep their own licenses. Wine is LGPL-2.1, and DXVK, MoltenVK and DXMT use their own open-source licenses. D3DMetal is Apple's, under Apple's own license; see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
