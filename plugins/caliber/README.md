# Caliber plugin (v15, read-only)

An HTML page styled like the app (the app's colours, square corners, mono for keys and chips, light and dark) with what a
repo knows of its [Caliber](https://app.caliberhq.io) project. Tabs on `project`, `agent` and `rig`.

- **Project screen:** one list (the designer's mock), not a board. A section per delivery status (not started, in progress,
  implemented, deployed, verified) when the server data is there, else per spec status (draft, in review, approved; an
  unknown status gets its own); empty sections are left out. Each section head is a mono-caps strip with its count at the
  right edge. Within a section: running rig first, then open PR, then title.
- **One row per spec:** fold chevron, title, under it key, version and open comments (accent), status pill (approved green
  outline, in review ink outline, draft filled), delivery bar with "2/5" (title attribute: delivery is the whole spec's),
  score with a red "N violated" (amber "2 missing · 1 unclear" when none is violated; green rows show the score), and the rig and PR at the right edge; empty cells stay blank. At a container width of 820px or more (720 was too tight for the score column) it is a table
  with a mono column head; narrower it is two lines plus a work line, the state text moves onto the meta line ("pop-ups v3 · 3 comments · 3 violated") because the score column is gone. The whole row opens the spec in Caliber (the title's
  link is stretched over the row); the chevron only folds it. Briefs and plans are the same row without a fold.
- **Wash:** a row (and its unfolded body) is washed by its check, like a terminal by its state: the state colour at 8% over
  the ground; red when any AC is violated, amber when any is missing or unclear, green when all are met, plain when
  unchecked or only worked out from findings; stale verdicts still tint. On a wash the small accent, red and green text takes
  a stronger step so it stays at 4.5:1 or more.
- **Unfolded:** TECH, WORK and CHECK rows from one left edge, hairlines only: tech doc and its status, per branch the
  branch (first, never wraps), age and PR (the rig is in the row above), the PR's check label ("Checked", same wording as the rig
  screen) with the Caliber link, then only the non-zero counts and the score ("24 met · 3 violated · 2 missing · 1 unclear ·
  score 75"; "independent" is said, "reported" is the default and left out); the acceptance criteria are the last fold. Rig and agent screens: the one matched PRD is the same row, unfolded,
  with no border. Page head: title at the left, Project and Branch links at the right.
- **ACs** are a wrapping grid of square tiles (just the number, file order; folded on the project screen, open on the rig
  and agent screens). Each AC has three separate states, shown side by side and never merged: its **verdict** (tile colour),
  its **comments** (corner marker) and the **spec level** (row: status incl. superseded/archived, "v5, approved v4"
  when the version is ahead of the approved one, and the delivery status labelled as the whole spec's, since it is not proof
  per AC). Verdicts come from `get_check_status` → `checks.conformance`, read by `state` first: `done`, `low` (line says
  "below the minimum <min>"), `stale`, `waived`, `not_required` with verdicts are used; `missing` ("Not checked against the
  spec"), `other_repository`, `not_applicable` (nothing per AC) and `not_linked` are not. Colours: met green (an AC in the spec
  that is neither in `unmet` nor `elsewhere`), violated red, missing grey with a red outline, unclear amber hatch, elsewhere
  blue ("in another PR"), unknown plain. Counts line (with elsewhere, score and reported/independent), "Out of scope" summaries
  (never paths), and a note when the verdicts are for an older head ("from <sha7>, branch moved on"; colours kept). Without
  usable verdicts, an AC named by an open conformance finding is outlined red dashed ("probably violated, worked out from
  findings"); everything else is plain. Delivery never colours a tile. The legend names the source and only the colours
  present. Rig and agent screens use their branch's check; the project screen the check of the PRD's branch whose `spec_key` is
  that PRD (open PR first, then newest). `verify_spec` is never called (it writes). Not done: the `since=` criteria diff
  ("changed since checked"), because the version the code was checked against is not known.
  Comments: `list_comments(state="all")` once per PRD; an AC with open criterion threads gets a corner marker (count when more than
  1; grey when all are outdated), "resolved only" shows nothing on the tile and "+n resolved" in the sheet. A tile's tooltip is
  `AC-n · state · comments · start of the text`; a tap opens a bottom sheet (Close, backdrop or Escape) with the state, Caliber's
  note, the full text with sub-items, open finding titles, and the open threads' comments (author, date, body capped at 1500
  characters, "(outdated)" marked). Bodies are data from Caliber, only ever set as text from an escaped JSON blob.
- **Work** (project screen): under each PRD, the host's local branches that match it (the rig screen's rules applied to the
  branch name, `feature/<key>` decisive) from `git for-each-ref refs/heads` and `git worktree list --porcelain`: branch,
  worktree folder, last commit age, a Caliber assure link, and the rigs running there. Rigs come from
  `rig ps --nodes -A --full --json` (read-only, 5 s timeout): a seat belongs to the deepest worktree its cwd is in; shown
  as rig name, agent count, running or stopped. No `rig` CLI or a failure: no rig lines, nothing else. With a token,
  each branch's `get_check_status` adds "PR #n" (link to github.com/<repo>/pull/n), the check label and state, and the
  assure link goes to the PR; at most 6 branches are checked and the page says how many were left out.
- **Rig and agent screens:** only the one PRD the rig name and the branch match (on the agent screen the branch is the agent's own: git in `PR_CWD`, so a worktree agent has its own), plus that branch's check, PR link and findings. Only the one PRD the rig matches, with its ACs open. The match scores the rig name (`PR_RIG`) and the
  project folder's branch against each PRD's key and title (lowercase word tokens; `app`, `rig`, `feature` and similar
  are ignored; `pop-ups` also matches `popups`); a tech spec's match counts for its parent. A tie or no hit shows
  "No PRD matches rig …" and lists the PRDs compactly.
- **From the server** (with a token): per spec, status, open comments (`open_threads`) and the portal link; the PRD's
  delivery status as a 5-step bar (not started, in progress, implemented, deployed, verified). On the rig screen also the
  branch's check state, the open code findings, and the ACs named by open `conformance` findings, marked on the AC with
  the finding's title. Caliber has no per-AC coverage, so nothing is called "covered".

Nothing linked (no `caliber:start` block, no `caliber.project` config, no `.caliber/specs/`): "Not a Caliber project".

## Server access

The person adds a Caliber project token (Connect tab in Caliber) in Settings > Plugins > Caliber (manifest `secret`). The
app passes the file as `PR_SECRET_FILE`; the plugin reads that file and nothing else (never `~/.claude.json`). Mode must be 600.

- The token can do more than read, so the guard is in code: `send()` refuses any request not in a frozen allowlist:
  `initialize`, `notifications/initialized`, and `tools/call` of `read_spec`, `get_check_status`, `list_findings`, `list_comments`. The
  self-test checks that `save_spec`, `approve_spec`, `set_delivery_status`, `check`, comment tools and others are refused.
- Calls carry `project=<slug>`: `read_spec(key)` per PRD and tech spec shown (in parallel, at most 12; the page says how
  many were left out), and on the rig screen `get_check_status(head_branch, head_sha, base_branch)` (also once per matched branch on the project screen) then, when it has a
  PR, `list_findings(pr_number, status="counts_as_open", kind="code")`. Only status, delivery, open_threads and url of
  a spec, the check label, and finding titles and AC numbers are kept. Spec `content`, evidence, paths, descriptions and
  comment bodies are never shown.
- Missing or empty token: the local page plus "Add a Caliber token in Settings > Plugins > Caliber". Readable by group or
  others: not used, and the page says so.
- 10 s budget. Any failure: "Caliber unreachable"; error text is never printed, so the token cannot leak. Exit 0.

## Where it reads from

| Thing | Source |
|---|---|
| Directory | `PR_CWD` on the agent and rig tabs (a worktree rig's branch lives there), else `PR_PROJECT`; the project tab uses `PR_PROJECT`; then the git top level. |
| Slug | `git config --local caliber.project`, else the first backticked word after "Caliber project" in the `<!-- caliber:start … -->` block of `CLAUDE.md`/`AGENTS.md`, else looser guesses (a `/projects/<slug>` link). |
| Specs | `.caliber/specs/*.md` frontmatter (`key`, `kind`, `title`, `status`, `version`, `parent`, `resource`; `type`, `description`, `tags` are read and ignored); `index.md` skipped. |
| ACs | List items `- **AC-n** text` of a PRD (any indent), in file order, numbers need not be in order; deeper items under one are its sub-items. `AC-n` inside a sentence is not one. |
| Branch | `git branch --show-current`. |

Every value from the files and the server is HTML-escaped; only `http(s)` links are made links.

## Matching a rig to a PRD

Words of the rig name and branch (lowercase, stop words like `app`, `rig`, `feature`, `fix`, `main` dropped) are compared
with a PRD's key and title, and its tech specs' keys and titles. A word matches a plural or short form (`catalogue` ~
`catalogues`). A text matches when the rig's words cover all of it (`home-screen` covers `home`) or share two words, so
`simple-design-review` does not match `design-system` on "design" alone. A `feature/<key>` branch is decisive. Exactly one
PRD must match; a tie or none lists the PRDs.

## Not verified

- Never run against the real server: the replies in the self-test are recorded from the answers file, not fetched.
  Whether the `project` argument and the head_sha/base_branch form of `get_check_status` are accepted as written is untested.
- The rig screen's branch is that of `PR_CWD` (the app should pass the first agent's cwd there).
- The app's html tab blocks `http(s)` link taps, so links do not open until the app hands them to the browser.

## Test

```sh
node caliber.mjs --self-test
PR_SCREEN=rig PR_RIG=my-rig PR_PROJECT=/path/to/repo node caliber.mjs > page.html
```
