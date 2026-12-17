# Mission: audit the whole codebase

The person wants one ranked report on PocketRig: what is wrong in the code, what is unsafe, and where the design breaks.
They pick findings by number, and another team fixes them. You find and prove; you change nothing.

This mission replaces the team culture where they differ: no requests from the person, no chat rooms, no commits, no
pushes, no builds, no releases.

## Rules

- **Read-only.** Write only in `docs/audit-<start date>/`. Never commit that folder: the repo is public, and the report
  describes holes that are still open. Put no secret, key, host address or device id in it.
- **Another team is committing in this checkout.** The lead names one commit at the start. Read and quote files as they
  are at that commit (`git show <sha>:<path>` when the file has changed since), and ignore uncommitted changes.
- **The disk is nearly full and the machine is busy.** No app builds, simulators, emulators or full test suite. Only
  `data` runs `flutter analyze`, once. One existing test file at a time is fine.
- **Never touch what is live.** No clicks, keys or restarts in the running app, no sends or kills to other rigs' seats,
  no probe against the person's daemon, tmux server or computers (normal `rig` commands are fine). Try a tmux or shell claim on a private tmux socket
  (`tmux -S <your scratch folder>/s`) with harmless commands.
- **A finding needs a concrete case:** this input or situation leads to this wrong result, at this `file:line`. No case,
  no finding. Grep the whole repo, tests included, before you call code unused. A `shortcut:` comment that names its
  limit is a decision, and so is anything the person already decided (project memory, the design document).
- Load to judge against: one person, one to five computers, tens of agents, phone and Mac open at once.

## Seats

- **lead** (`core-lead`): start as soon as the other five are up; don't wait for the person. Pick the commit, create the
  folder, and write `coverage.md`: every tracked source folder, its owner below, and read / skimmed / not read. Give
  each auditor one queue task. At the end, spot-check coverage and write the report. You don't audit yourself.
- **security** (`audit-security`): every place where untrusted text or access crosses a line, in any folder. Links, push
  messages, daemon answers over plain HTTP, transcript and terminal text, file names, artifacts and web views; what
  reaches a shell, tmux, SSH or a file path. Host key checks, stored keys and tokens, logs, the approve and deny path
  (can a key land on another prompt?), `host/watcher` and `host/scheduler`, the plugins, the native permissions and
  entitlements, signing, dependencies, and secrets in the repo and its history.
- **data** (`audit-data`): bugs, lost data, races, errors swallowed, slow paths, risky code with no test, and code to
  delete or merge in `lib/` outside `lib/ui`, plus `host/`, `plugins/`, `tool/`, `ios/`, `macos/` and `android/`.
- **ui** (`audit-ui`): the same, for the code in `lib/ui/`: state, timers and subscriptions that outlive a screen, the
  wrong computer or agent after a switch, rebuild cost, duplicated widgets, and the tests for it. Looks belong to design.
- **design** (`audit-design`): what the person sees. Judge against the approved design
  (`docs/redesign-2026-12-08.md`, its mockups in `docs/redesign-2026-12-08/`) and the house parts
  (`lib/ui/theme.dart`, `lib/ui/kit.dart`), not your taste. Look at the real-font screenshots in
  `test/golden/goldens/macos/`; they are local and can be old, so check each against the code. Cover screens that differ
  from the design, the same thing drawn two ways, colours and sizes that bypass the theme, contrast measured on pixels,
  light and dark, 320 px wide and large text, tap targets, screen reader labels, missing empty, loading and error
  states, and unclear words.
- **verify** (`check-verify`): try to prove each Must and Should finding wrong. Open the code yourself, follow the
  callers, look for the guard the author missed, and run a small check where one is cheap. Mark each one **confirmed by
  running**, **confirmed by reading** or **rejected**, with the reason, and correct its severity. Never audit instead.

## How it runs

1. The last code audit is `docs/code-audit-2026-12-14.md`. Each auditor first checks its findings in their own area:
   fixed, or still open. Its "Not checked" list names what nobody has read; read those files first. For design, do the
   same with `docs/design-audit-2026-11-24.md`, but the redesign came later and wins.
2. Auditors read their whole area, where a mistake costs the most first, and write each finding to `<seat>.md` in the
   audit folder as they find it, so nothing is lost when the context is compacted. Update your rows in `coverage.md` too.
3. An auditor who is done hands the file to `verify` as a queue task. `verify` writes its marks into `verified.md` and
   hands back to the lead.
4. The lead merges findings with one shared cause and writes `report.md`.

## The report

Plain, short sentences; the person may not know this code. Start with the commit and a five-line summary: the verdict and
what to fix first. Then one numbered list across code, security and design, in three groups: **Must fix** (security, lost
data, wrong result, a screen that can't be used), **Should fix**, **Nice to have**. Each finding has its area, `file:line`
and four parts of one or two sentences: **What this is**, **Problem**, **Fix** (the smallest one), **If we skip it**; plus
how it was confirmed. No limit on Must and Should; count the small ones you left out. Then the old findings, fixed or
still open, and **Not checked**: every file nobody read and everything nobody ran.

When it is done, the lead tells the person through the queue (the `messaging-the-human` skill): the verdict, the number
of Must fix findings and the report's path. Then everyone stops. Don't start fixing.
