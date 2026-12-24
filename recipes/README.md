# Presets

Each file here is a preset: the settings that were tested for one game or launcher, and what
Schnitzel installs for it. They appear on the Install page. Add one by pull request.

The easy way: get the game running, then choose **Make Report…** on its page. That makes such a file from
your settings, to save or to paste into an issue. Check it before adding it here: the steps are only a start.

One JSON file per preset, named after its `id` (`steam.json` has `"id": "steam"`).
`scripts/test.sh` checks every file here.

## Fields

| Field | Required | What it is |
|---|---|---|
| `formatVersion` | yes | `1`. Schnitzel skips files with a newer format. |
| `id` | yes | Lowercase letters, digits and dashes; the file name without `.json`. |
| `name` | yes | The game's or launcher's name. |
| `kind` | yes | `game` or `launcher`. |
| `store` | no | Where a game comes from, for example `Steam`. |
| `rating` | yes | `works`, `worksWithExtraSteps`, `doesntWork` or `notTested`. Anything but `notTested` needs `tested.date`. |
| `summary` | yes | One or two sentences for the list. |
| `settings` | yes | The Pfanne settings to use; leave out what should stay as in a new Pfanne. See below. |
| `installs` | yes | `id`s of launcher presets to install first, in order. `[]` for none. |
| `installer` | launchers only | How to install the launcher. See below. Games are installed through their launcher. |
| `dependencies` | yes | Winetricks verbs installed first, in order (for example `["vcrun2022", "corefonts"]`). `[]` for none. Needs an engine with `cabextract` (26.3.0-9 or later). |
| `steps` | yes | What the user does after Schnitzel is done, in order. |
| `notes` | yes | Limits and workarounds worth knowing. |
| `tested` | yes | `date` (`YYYY-MM-DD`), `engine`, `graphics`, `mac` and `macOS` it was tested with. `{}` if untested. |

### `settings`

| Field | Values |
|---|---|
| `windowsVersion` | `winxp64`, `win7`, `win8`, `win81`, `win10`, `win11` |
| `graphics` | `auto`, `d3dMetal`, `dxmt`, `dxvk`, `wineD3D`. Use `auto` unless the game was tested and needs something else: every game then gets LegacyMetal (DirectX 1 to 9, Glide), DXMT (10 and 11) or D3DMetal (12). `d3dMetal` needs D3DMetal installed (it comes with the app). Never `dxmt` with the Rockstar Games Launcher. |
| `sync` | `msync`, `esync`, `none` |
| `highResolutionMode`, `dlss`, `forceVSync`, `metalHud` | `true` or `false` |
| `halfVSync` | `true` next to `forceVSync`: at half the display's refresh rate |
| `programs` | Settings for single programs, by file name (`"game.exe"`): `dlss`, `forceVSync`, `metalHud`, `environment` (variables), `commandLineAppend`, `fastMath`, and the graphics choices `usesDXVK`, `usesDXMT`, `usesLegacyMetal`. Only what the game really needs. |

### `installer`

| Field | What it is |
|---|---|
| `url` | The maker's own download (https). Downloaded fresh each time. |
| `arguments` | Arguments for a silent install. |
| `installs` | The program the install leaves behind, as `C:\...`. |
| `waitWhileRunning` | Parts of process names that still belong to the install (some installers hand over to others and exit). |
| `startAfterInstall` | Start the installed program when the install is done. |

## Example

See [gta-v-legacy-steam.json](gta-v-legacy-steam.json) for a game and [steam.json](steam.json) for a launcher.
