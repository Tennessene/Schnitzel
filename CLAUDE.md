# Schnitzel: rules for Claude Code

`SCHNITZEL_PLAN.md` is the single source of truth. This file only lists the rules every session
needs before reading it; the reasons live in the plan. Don't copy plan content in here.

## Start of every session
- Read `SCHNITZEL_PLAN.md` in full; it's short. Open `docs/engine.md`, `docs/findings.md` or
  `docs/ideas.md` only for the section you need. Also read `docs/HANDOFF.md` if it exists (a local note from the previous
  session, ignored by git). If they disagree, the plan wins. Once the plan is confirmed up to
  date, delete the handoff.
- Check `git status`, the current branch and the latest commits before doing anything.

## How Anston works
- He plans in a separate chat and pastes your reports there. No deadline: pick the most solid
  approach, not the fastest.
- Small commits, compile-check every step, feature branches. Never push to `main` unless he asks.
- Ask him before big refactors, removing features, or installing anything on his Mac outside
  the repository.

## Hard rules (the plan section explains why)
- D3DMetal may ship inside the app, but only unchanged from Apple's own download, with Apple's
  license, and only while Schnitzel is non-commercial. Never in git, never in an engine release,
  never from CrossOver or Sikarugir. (Ground rules)
- Never open, decompile, copy or ship CrossOver's closed files. Reimplementing behavior from
  observation and CodeWeavers' open source is fine (Ground rules); symlinking CrossOver's files
  into a scratch prefix for a one-off comparison is fine, never into the repo or a release
  (docs/engine.md: DXVK compiler).
- When debugging, compare against CrossOver's own Wine, not Sikarugir's engine. (Ground rules:
  Diagnosing)
- Windows-side files are built only with the pinned MinGW-w64 GCC 13.2, never Clang or
  llvm-mingw. (docs/engine.md: Toolchain)
- DXVK stays on 1.10.x, never 2.x. (Don't try again)
- Auto graphics, per game: DirectX 1 to 9 and Glide LegacyMetal, 10 and 11 DXMT, 12 D3DMetal. Never DXMT
  for a whole Pfanne by itself. (Architecture)
- Engine releases stay drafts until Anston has tested them. (Ground rules: Branches and releases)
- Work on copies of his Pfannen and logs, never the originals. (Ground rules: Diagnosing)
- Don't run the Rockstar Games Launcher in CrossOver and Schnitzel at the same time.
  (Don't try again)
- Don't run two things at once that use his Mac's Wine, Pfannen or the same files. (Anston's
  rule; one example of why: the Rockstar finding above)

## UI wording
- Containers are "Pfanne"/"Pfannen"; everything else is in English.
- No CrossOver names, logos, colors, wording or layouts. (Ground rules)

## Keeping things current
- When you learn something that changes the plan, update `SCHNITZEL_PLAN.md` in the same commit
  and tell Anston why. Ask him first if it's a major change (decisions, rules, milestones);
  status and evidence updates are fine. (Ground rules: Working with Anston)
- Anything that matters long-term goes in the plan or its docs, not in the handoff note or this file.
- Keep the plan short: details, evidence and history go into `docs/`, in the section they belong to.
  The plan gets only the consequence. Replace outdated statements, don't add a second one.

## When context gets full
- Commit and push what works, and update the plan.
- Write a fresh local `docs/HANDOFF.md` (never committed): what's in progress, the exact next
  step, uncommitted or WIP work, the GitHub Actions state, and what was tried and failed.
- Then tell Anston.

## Reports to Anston
- Lead with what it means for him and what he needs to decide, in plain terms; then the
  technical details.
- Say exactly what to build, click and check, and what to send back if something breaks.
