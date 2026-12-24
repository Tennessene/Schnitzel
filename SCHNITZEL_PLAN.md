# Schnitzel: Project Plan

Schnitzel is a free, open-source Mac app for running Windows games, with an interface that is as easy to use as CrossOver's but has its own look. It is a SwiftUI app of its own that manages its Pfannen and runs Wine directly. It builds on the work of Sikarugir, Kegworks and Wineskin, and reuses selected parts of **Whisky**'s WhiskyKit (GPL-3.0). Tagline: *"Windows games, pounded flat for your Mac."*

It lives at `github.com/Tennessene/schnitzel`, a **standalone project**, not a fork. (Early work began in a fork of Sikarugir's public landing repository, now `Tennessene/schnitzel-old`, which held no app source code.)

**This file is the single source of truth, and short on purpose** (split up December 24, 2026). It holds the rules, the decisions, how Schnitzel works, where it stands and what's next. Everything else is in three files, to be opened only where needed; if they disagree with this one, this one wins:

| File | What's in it |
|---|---|
| [docs/engine.md](docs/engine.md) | How the engine is built, every Wine patch, all engine releases, the toolchain, CI caches, the sources mirror, Alloy's fixes, Faster math |
| [docs/findings.md](docs/findings.md) | How each part of the app was built, and the investigations: Steam, the Rockstar Games Launcher, GTA V, TrackMania, what CrossOver does |
| [docs/ideas.md](docs/ideas.md) | Later ideas: launchers on the graphics chip, KosmicKrisp, the ARM64 engine |

**Keeping it short:** a new result goes into one of the three files, in the section it belongs to. Here only its consequence changes, in a line or two. When something is decided anew, replace the old statement, here and there; don't add a second one.

Comments in the code and in `engines/` name sections of the old, long plan. "Own engine builds", "Toolchain", "Build tools", "Runners", "Sources mirror", "CI caches" and "DXVK compiler" are in engine.md; "Program settings", the Phases and everything about a program or game are in findings.md.

---

## Ground rules

- **Do not copy CrossOver.** No CrossOver code, logo, icons, colors, wording ("Runs Great", "Limited Functionality"), star graphics or pixel-exact layouts. Borrowing general UX patterns (sidebar, install catalog, per-container settings) is fine.
- **Reimplementing CrossOver's closed parts is allowed; copying them is not** (Anston, November 2026). Schnitzel may write its own versions of what CrossOver's closed launcher, compatibility database and helpers do, based on observed behavior (process arguments, environment variables, loaded files, a user's own bottle files) and on CodeWeavers' open source. Never open, decompile, copy or redistribute CrossOver's closed program files (the `wine` launcher script, `cxcompatdb.so`, `cxfixes.xml` and the like).
- **Match CrossOver's behavior by default** (Anston, December 16, 2026): find out how CrossOver does something and do the same, unless very confident that another way is better; then note the difference and the reason. This is about how things work, not how they look.
- **License: GPL-3.0,** because Whisky code is reused. Files copied from Whisky keep their copyright headers plus a note on Schnitzel's changes. Code taken from Sikarugir's LGPL-2.1 Configure sources would keep its LGPL notices. The README credits Sikarugir, Kegworks, Wineskin, Whisky, Wine, CodeWeavers, Gcenx, Alloy and x87sidecar.
- **D3DMetal ships inside the app, under Apple's license** (Anston, December 18, 2026). The license in the Game Porting Toolkit 3.0 (EA18380, August 17, 2023; the same text in 4.0 beta 3 and 4) allows distributing it "solely for non-commercial purposes" (2A iii) and shipping the framework in its entirety, or any part of `redist`, separately (2C). The conditions, all required:
  - **Schnitzel stays non-commercial:** no paid version, no sale as part of something else. Anyone who uses it commercially must leave D3DMetal out, which is why the app can be built without it.
  - **Unchanged, from Apple's own download only** (never from CrossOver or Sikarugir), with Apple's `License.rtf` and `Acknowledgements.rtf`. Never decompile or patch it (2D).
  - **Separate from the GPL code:** Schnitzel never links to it; only Wine loads it. Apple can end the license (5), so it must stay easy to remove: not in git history, not in engine releases.
  - Not settled by the text, and the same for a copy users import themselves: Apple grants *use* "for the sole purpose of developing, testing, or evaluating video games" (2A i). This is a reading of the license, not legal advice.
- **Look:** the app looks exactly like the design Anston chose (December 16, 2026: "match it pixel for pixel"). `Design.swift` has its colors, icons and controls; use them for everything new.
- **Terminology:** a bottle or wrapper is a **Pfanne** (plural **Pfannen**) everywhere in the interface; the rest is in English. Internal code names can stay whatever is clearest.
- **Small steps, no deadline:** the approach that gives the best result, not the fastest. One feature per branch, small commits, each step compile-checked and unit-tested.
- **Working with Anston** (his rules): ask before major changes to this plan (status and evidence are fine), before big refactors or removing features, and before installing anything on his Mac outside the repository. Report in plain terms first (what it means for him and what he needs to decide), then details, then exactly what to build, click and check. `docs/HANDOFF.md` is a local, untracked note for switching sessions, written only when he asks, and deleted by the next session once this plan is up to date.
- **Diagnosing:** compare with CrossOver's own Wine (observe processes, environment, loaded files, his bottle read-only), never with Sikarugir. Work on APFS clones of his Pfannen. Test Pfannen never use the links to his real Documents, Downloads and other folders (`check-programs.sh` replaces them with empty folders). Keep test paths short: Wine can't load DLLs whose full path is longer than 260 characters. Ask him before running anything in Wine, and never run two things at once that use Wine, his Pfannen or the same files.
- **Branches and releases:** work happens on feature branches; `main` only gets what Anston has agreed to. An engine is a draft until it has passed its checks on his Mac **and** he has tested it; then he says when to publish. Engine releases aren't marked as the repository's Latest, so app releases can be. The program checks (Rockstar Games Launcher, Steam) run on his Mac, not in CI, until he says otherwise.

---

## Architecture

- **Build:** a Swift package with `SchnitzelKit` (core logic, no UI), `Schnitzel` (the SwiftUI app) and `schnitzel-cli` (the app's own code from the command line, for checks). `scripts/build-app.sh` makes `Schnitzel.app`. Full Xcode isn't required; with the Command Line Tools 27 the scripts use the macOS 26.5 SDK (`scripts/sdk.sh`; [why](docs/findings.md#building-with-the-command-line-tools-27-december-21-2026)).
- **Pfanne on disk:** a folder under `~/Library/Application Support/Schnitzel/Pfannen/<name>/` with a `Pfanne.plist` (settings and pinned component versions) and the Wine prefix.
- **Components** live side by side under `~/Library/Application Support/Schnitzel/Components/<component>/<version>/`, so Pfannen pin a version and can roll back. A working Pfanne is never updated by itself. Offered are only Schnitzel's own engine and DXVK, DXMT (and its fork Mullion), D3DMetal and LegacyMetal (Anston, December 24, 2026). MoltenVK and the other libraries are inside the engine.
- **Which graphics a game gets on Auto** (Anston, December 24, 2026):

  | The game uses | It gets | Otherwise |
  |---|---|---|
  | DirectX 1 to 9, DirectDraw, Glide | LegacyMetal | WineD3D |
  | DirectX 10 or 11 | DXMT | DXVK for 10, the Pfanne's own for 11 |
  | DirectX 12, or signs of both 11 and 12 | D3DMetal | Wine's own Direct3D 12 |

  - Read from the game's files before a start, while nothing runs in the Pfanne (`GameGraphics`, `DetectedGraphics`). A choice on the game's page wins, and so does WineD3D or DXVK chosen for the whole Pfanne. Launchers are left out.
  - "Otherwise" applies without the component, or with an engine older than 26.3.0-12.
  - **GTA V Legacy** draws with DirectX 11 but also names 12, so it stays on D3DMetal. That is wanted for now: with DXMT v0.80 its world washed out to white. To be tried with v0.81. Watching a running game to find out whether it uses 11 or 12: Anston said no (December 24, 2026).
  - **A whole Pfanne never gets DXMT by itself,** because launchers would get it too. The Rockstar Games Launcher always keeps WineD3D (`usesWineGraphics`): D3DMetal lacks a function it needs, and with DXMT v0.81 its loading window stays black.
- **How one Pfanne holds several graphics layers:**
  - *The Pfanne's own* (the builtin slot): D3DMetal if it's imported, otherwise WineD3D. D3DMetal and DXMT replace Wine's builtin `d3d11` and `dxgi`, so only one of them can fill it. Schnitzel runs such a Pfanne from an *engine assembly*, an APFS clone of the engine with the layer's files laid over it (`Components/Assemblies/`, rebuilt if missing). It keeps the replaced originals in `lib/schnitzel-wine-graphics`.
  - *Single programs* get a folder of their own that Wine searches first: Wine's originals through patch 0002, LegacyMetal and DXMT through patch 0009 (`SCHNITZEL_DLLPATH_n` with a program list).
  - *DXVK* is copied into `system32` and `syswow64` and switched on per program or for the Pfanne with registry overrides. Its `dxgi` is never used, Wine's is, as in CrossOver. `d3d9`, `d3d10core`, `d3d11`, `d3d12` and `dxgi` always have explicit Pfanne-wide overrides, never a global `WINEDLLOVERRIDES`, which would beat the per-game ones.
- **Faster math:** 32-bit programs run through x87sidecar by default (engine 26.3.0-13; a switch on the game's page turns it off), because Rosetta calculates their old floating point in software.
- **Program settings** (`ProgramSettings`, `ProgramDefaults`): what single programs need, such as Steam's browser drawing in software. Built-in ones, then what was detected, then the user's or a preset's.
- **Environment variables** (Metal HUD, DLSS, Force VSync, others) are per Pfanne, and a game can have its own (`ProgramEnvironment`): with Wine patch 0021 (engine 26.3.0-14 on) also when Steam starts it. MSync, on by default, is only per Pfanne.

---

## Where it stands (December 24, 2026)

- **All seven phases are done and in `main`:** skeleton, engine and Pfanne core, own engine builds, the main interface, game presets, graphics per game, the component updater. Since then: LegacyMetal, DXMT per game, Faster math, a cleaned-up Components page, own settings and environment variables per game, compatibility reports, importing CrossOver bottles and Sikarugir wrappers (the last two not in the public app 0.1.1 yet).
- **Engine:** 26.3.0-14 (patches 0001 to 0021) is published since December 24, 2026, after its checks and Anston's own test with TrackMania and GTA V.
- **Runs:** Steam, the Rockstar Games Launcher, GTA V Legacy (D3DMetal), TrackMania Nations Forever (WineD3D or LegacyMetal, with Faster math), the Unreal Tournament demo (LegacyMetal).
- **DXMT v0.81** is recommended: small DirectX 10 and 11 programs draw right, 32-bit and 64-bit. **No real game has been tried with it.**
- **The app:** 0.1.1 is public on GitHub since December 24, 2026 (0.1.0 the same morning), as a test version (pre-release), signed ad hoc, so macOS blocks it at first. New versions come from `scripts/package-app.sh`, with the number in `VERSION`; the app doesn't update itself.

## Next

1. **More games on 26.3.0-14,** if Anston has them: a DirectX 10 or 11 game with DXMT v0.81, and a second old 32-bit game.
2. **Reports about 0.1.1** from other people, as they come in.
3. **GTA V:** its small stutters are still there with -12. First test: a lower resolution, because the graphics chip needed 13 to 14 of 16.7 ms per frame. Also DXMT v0.81, for the white picture.
4. **Launchers drawn by the graphics chip,** as on a Windows PC, done properly and not by workarounds (Anston, December 24, 2026): our own DXMT build with the two missing parts, and a Wine patch for Steam's window ([ideas.md](docs/ideas.md#launchers-drawn-by-the-graphics-chip)).
5. **Then, from the ideas list** (Anston, December 24, 2026): GTA V's "VSync Half": D3DMetal ignores it, so Force VSync gets a Half of its own (Anston, December 24, 2026; Wine patch 0022 on branch `half-vsync`, even with D3DMetal in test programs; next a draft of engine 26.3.0-15 and GTA V; [ideas.md](docs/ideas.md#smaller-ideas)).
6. **KosmicKrisp,** if it can be built for x86_64 ([ideas.md](docs/ideas.md#kosmickrisp-instead-of-moltenvk)).
7. **TrackMania against a real PC** (Anston's ThinkPad L15): same track, low resolution, same settings, VSync off.

**LegacyMetal has a chat of its own** (`~/Documents/LegacyMetal`). It adds the license (GPL-3.0) and a download to Components. Until then other users' old games get WineD3D.

**Waiting for Anston:** a paid Apple developer account (no warning on downloaded copies, and needed for an ARM64 engine); a self-signed certificate, so macOS stops asking for the microphone and Documents after every build; whether to report upstream the Wine deadlock (patch 0005), the Wine crash (0007) and the MoltenVK bug; whether he has a game controller, for Alloy's controller fixes.

---

## Don't try again

The full list with reasons is in [findings.md](docs/findings.md#tried-and-didnt-work-dont-repeat). The ones that cost the most:

- **Clang or llvm-mingw for Windows-side files:** Steam can't sign in and the Rockstar launcher fails. Only the pinned MinGW-w64 GCC 13.2.
- **DXVK 2.x:** needs Vulkan features MoltenVK lacks. Stay on CodeWeavers' 1.10.3.
- **DXVK for DirectX 9 games by default:** it hung the graphics chip in TrackMania.
- **DXVK for GTA V:** crashes, in CrossOver too.
- **DXMT for the Rockstar Games Launcher,** as of v0.81. Its big window is drawn by `SocialClubHelper.exe` and says nothing about it; look at the small loading window.
- **The Rockstar Games Launcher in CrossOver and Schnitzel at the same time:** they share files, and the second waits forever.
- **Unlocking GTA V's resolution menu:** CrossOver has the same problem.
- **Releasing by pushing a tag:** use `gh workflow run engines.yml --ref <branch> -f release=<version>`.
- **Changing anything in `engines/` without need,** comments included: it's part of the cache keys and rebuilds much of the engine.

## Testing

- Every step: `scripts/test.sh` (unit tests) and a build. Before a merge: tested in the app on an Apple Silicon Mac, with written steps that say what to build, click and check, and what to send back if something fails.
- Every engine: CI's package check and prefix checks, then on Anston's Mac the short check of the draft and `engines/scripts/check-programs.sh` (Rockstar Games Launcher and Steam in a fresh Pfanne), then his own test.
- Whoever judges a picture looks at the right window: check which process it belongs to.
