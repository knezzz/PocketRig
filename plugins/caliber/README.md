# Caliber plugin

An HTML page, styled like the app (its colours, square corners, mono for keys and chips, light and dark), that shows what
the repo's [Caliber](https://app.caliberhq.io) project knows about each PRD, at a glance on a phone and in full at 1200 px.
Tabs on `project`, `agent` and `rig`. Nothing linked (no `caliber:start` block, no `caliber.project` config, no
`.caliber/specs/`): "Not a Caliber project".

## What the page shows

**Project screen:** one card per PRD, grouped by delivery status (in progress, implemented, deployed, verified, not started),
in board order (a running rig first, then an open PR, then the title).

A folded card says:

- the title, key and version, the spec status and the delivery and stage pills;
- Caliber's numbers, "44 of 77 met · 4 not met", from `get_deliverable.criteria`: the only numbers on any view;
- the AC strip: one small square per AC in its status colour;
- when the strip's met count differs from Caliber's, one line: "Checks mark 5 met; Caliber counts 44.";
- chips: tech spec, plan, links (Figma and others), relations, PRs with their check, the rig working on it, open threads.

An unfolded card adds, in three columns at 1200 px and one on a phone:

- **Related:** tech spec and plans, related specs with Caliber's relation note (`required_by`, `relates_to`), links;
- **Work:** PRs with their check, local branches, worktrees and the rigs running in them;
- **Threads:** each thread (who, on which AC or section, the date, the latest words in two lines, a link to it in Caliber);
- **Acceptance criteria:** a tile per AC, by section. A tap opens a sheet with the AC's text, its status and the check it
  came from; **Open in PRD** opens the reading view at it.

**Rig and agent screens:** the PRD pinned for the rig, else the one its name and branch match (below), as the same card,
already open and with the AC text. A note says when the check of this branch is for an older commit. Below it, "Not this
one? Pin a PRD" lists every other PRD with a **Pin** button. No match: every PRD to pin.

Nothing important is cut with an ellipsis: numbers, notes and thread counts wrap. A page shows at most 240 KB: the strips
and tiles are drawn by a small script from one JSON blob (one character and one id per AC), so multipluscard (18 PRDs,
about 1,230 ACs) is under 200 KB; over the budget the AC data is left out and the numbers stay.

## Where the numbers and colours come from

- **Numbers:** `get_deliverable.criteria` (met, of, not met, unclaimed), the same figures as Caliber's deliverable page.
- **AC list and text:** Caliber's latest text (`read_spec.content`). The local `.caliber/specs` file is used only when
  Caliber is unreachable or there is no token.
- **AC colour:** Caliber gives totals, not which ACs are met. Per AC the plugin uses the checks of the PRD (this branch's
  own check first on a rig or agent screen, then the PRD's deliverable PRs, open and merged; `get_check_status`): the first
  check with a verdict wins. Listed as unmet: violated, missing or unclear. Listed as elsewhere: in another PR (only when no
  check has another verdict). Not listed: met, but only if that check judged every AC; otherwise no colour. States `done`,
  `low`, `stale`, `waived` and `not_required` with verdicts are used. Strip characters: `m` met, `v` violated, `x` missing,
  `u` unclear, `e` in another PR, `-` no verdict. Delivery and PR status never colour an AC.
- **Gap, for Caliber:** please return the per-AC result the deliverable page already counts (for example
  `criteria.items: [{id, status, pr, checked_version}]`), and in a check the spec version it judged and the ids it found met.
  Today a check lists only the ACs not met and does not say which version it judged. Details: `docs/caliber/per-ac-source.md`.

## Calls and time

`get_project`; then per PRD `read_spec`, `get_deliverable` and `list_comments` together; then `get_check_status` for each
PRD's PRs (open first, then newest merged; at most 14 calls in flight, the rest counted as "left out") and, on a rig or agent
screen, the own branch by name. Every call has its own try and deadline and the whole fetch ends within 7 s of the app's
10 s; a reply of the wrong shape counts as a failure. A failed call empties its own fields and the page says what is
missing ("comments unavailable"); it never blanks the page. Local git (`git worktree list`, `git for-each-ref`) and
`rig ps --nodes -A --full --json` (read-only, 5 s timeout) fill branches and rigs; without the `rig` CLI there are no rig
lines.

On a slow fetch the comment lists are dropped first: the page says "threads not loaded"; numbers and AC colours are kept.
Pull to refresh.

## Reading and discussing a spec

In the app (which gives the page its `act` path) a tap on a title, a TECH or PLAN item, or **Open in PRD** opens the spec in
the tab over the list; Back or Escape returns. Tabs for the family: PRD, its tech specs and their plans. The text is the
latest from `read_spec`, else the local file, parsed on the host into a tree and built with `textContent` only. Threads sit
under their AC or heading; select text and tap **Comment** to comment (on the AC or section the selection is in, with the
selection quoted); **Reply** under each open thread; **Resolve** takes two taps. After each action the threads are read again.
Without a token the text is the local file and the page says how to comment. A doc's answer is kept under 240 KB.

`node caliber.mjs act` with `PR_ACTION` and `PR_ARGS`: `doc {key}`, `comment {key, body, anchor}`,
`reply {key, thread_id, body}`, `resolve {key, thread_id}`, `pin {key}` (rig and agent screens only; an empty key unpins).
Keys are plain (`[\w.-]`), thread ids `[\w-]{1,64}`, bodies 1-10,000 characters. On failure: exit 1 with Caliber's words or
one of ours on stderr, never a transport error's text.

## Pins

**Pin** saves the PRD for this rig in `~/.config/pocketrig/caliber-pins.json`, keyed by the repo (its main checkout, so all
worktrees share it) and the rig name (the branch when there is no rig). A pin wins over any match. The file is outside the
plugin folder, so installs and updates never touch it. Pull down to refresh after pinning.

## Server access

The person adds a Caliber project token (Connect tab in Caliber) in Settings > Plugins > Caliber. The app passes the file as
`PR_SECRET_FILE`; the plugin reads that file and nothing else. Its mode must be 600; readable by group or others is not used
and the page says so.

A project token works only in its own project. For several projects enter `slug:token` pairs separated by spaces, e.g.
`multipluscard:TOKEN mmodra:TOKEN`; the pair whose slug is exactly the repo's (from its Caliber block or
`git config caliber.project`) is used, and no pair for it means "Add a Caliber token". A single bare token is used for every
project. In the file itself, one pair per line and `slug token` lines also work.

The token can do more than read, so the guard is in code. `send()` refuses any request outside a frozen allowlist:
`initialize`, `notifications/initialized`, and `tools/call` of `get_project`, `read_spec`, `get_check_status`,
`list_findings`, `list_comments`, `get_deliverable`. Only on the `act` path are `add_comment`, `reply_comment` and
`resolve_comment` added. The tab itself never reaches them, and `get_check_status` is always asked by PR number or by branch
name, never with a head commit, which would make Caliber create a check. The self-test checks that `save_spec`,
`approve_spec`, `set_delivery_status`, `set_spec_status`, `check`, `fix`, `file_bug`, attachments and the comment tools
outside `act` are refused.

Any failure of the whole fetch: "Caliber unreachable". Error text is never printed, so the token cannot leak. Exit 0.

## Where it reads from

| Thing | Source |
|---|---|
| Directory | `PR_CWD` on the agent and rig tabs (a worktree rig's branch lives there), else `PR_PROJECT`; the project tab uses `PR_PROJECT`; then the git top level. |
| Slug | `git config --local caliber.project`, else the first backticked word after "Caliber project" in the `<!-- caliber:start … -->` block of `CLAUDE.md`/`AGENTS.md`, else a `/projects/<slug>` link. |
| Specs | `.caliber/specs/*.md` frontmatter (`key`, `kind`, `title`, `status`, `version`, `parent`, `resource`); `index.md` skipped. |
| ACs | List items `- **AC-n** text` of a PRD, in file order; deeper items are sub-items. |
| Branch | `git branch --show-current`. |

Every value from Caliber and the files is HTML-escaped or set with `textContent`; only `http(s)` links are made links.

## Matching a rig to a PRD

Words of the rig name and branch (lowercase, stop words like `app`, `rig`, `feature`, `fix`, `main` dropped) are compared
with a PRD's key and title and its tech specs'. A word matches a plural or short form (`catalogue` ~ `catalogues`) and, in
words of 6 letters or more, a one-letter typo. A text matches when the rig's words cover all of it or share two words. A
`feature/<key>` branch is decisive. Exactly one PRD must match.

When none or several do, a fuzzy pass (rig and agent screens only) scores each PRD family's text on the rig's words (rarer
words weigh more). The best is the guess when it scores 3 or more and at least twice the next, and the page says it is a
guess; otherwise the PRDs are listed to pin, closest first.

## Not verified

- The comment actions have not been sent to a real server: the self-test drives them against a fake. Posting writes to the
  team's real spec, so try it first on a spec you own.
- Projects other than multipluscard need their own token (one per project); until installed their numbers cannot be compared
  with Caliber's.
- The app's html tab may block `http(s)` link taps until the app hands them to the browser.

## Test

```sh
node caliber.mjs --self-test
PR_SCREEN=project PR_PROJECT=/path/to/repo PR_SECRET_FILE=~/.config/pocketrig/secrets/caliber node caliber.mjs > page.html
PR_SCREEN=rig PR_RIG=my-rig PR_CWD=/path/to/worktree node caliber.mjs > page.html
```

Keep rendered pages out of git: they contain the client's spec text.
