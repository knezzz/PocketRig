# Caliber plugin (v23)

An HTML page styled like the app (the app's colours, square corners, mono for keys and chips, light and dark) with what a
repo knows of its [Caliber](https://app.caliberhq.io) project. Tabs on `project`, `agent` and `rig`.

- **Project screen:** one list (the designer's mock), not a board. A section per delivery status (not started, in progress,
  implemented, deployed, verified) when the server data is there, else per spec status (draft, in review, approved; an
  unknown status gets its own); empty sections are left out. Each section head is a mono-caps strip with its count at the
  right edge. Within a section: running rig first, then open PR, then title.
- **One row per spec (the Outline row, 44px, two lines):** fold chevron, a type badge (PRD, Tech spec, Plan, Brief; shape, glyph and
  word, colour is kept for state), the title, then key, version and open comments (accent; hidden under 560px). Line two is
  the plain sentence: "3 not met · 2 missing · 1 unclear · 12 of 18 met", "All 9 criteria met", or "Not checked yet. No pull
  request has been checked against this spec." (Caliber's coverage when it has counted, else the checks' verdicts). At the
  right: the Progress meter (5 steps and the word: Not started, In progress, Implemented, Deployed, Verified; the "n/5" is
  in the title), the Criteria meter (a stacked bar over the criteria and "N/M met", or "Not checked") and the status pill
  (approved green outline, in review ink outline, draft filled). Under 560px the row is badge, title and pill, then the
  sentence across the width. The rig, when one runs on a matching branch, ends line two at 560px or more. The whole row
  opens the spec in Caliber (the title's link is stretched over the row); the chevron only folds it. Briefs, plans and tech
  specs with no PRD are the same row without a fold (key and comments on line two).
- **Wash:** a row (and its unfolded body) is washed by its check, like a terminal by its state: the state colour at 8% over
  the ground; red when any AC is violated, amber when any is missing or unclear, green when all are met, plain when
  stale verdicts still tint. A row with no usable check is washed by its delivery instead: not started plain, in progress amber, implemented and deployed blue, verified green (the check always wins when there is one). On a wash the small accent, red and green text takes
  a stronger step so it stays at 4.5:1 or more.
- **Unfolded (project tab):** children as 34px rows with a rail at the left: Tech spec (badge, title, comments, pill), Plan
  (under its tech spec), the branch's Work and Check rows, then one row per PR from Caliber's deliverable (not repeated where
  a Work row shows it): the PR chip, its check label, the merged date. A PR chip is the link to GitHub and **Caliber's own
  state word** beside it (open green, merged blue, closed red, any other string as sent, grey, cut past 12 characters; no draft
  or CI runs, they are not in the data). "No tech spec or plan yet" and "No pull requests yet" when there is none. Then the
  criteria block: "Criteria: 12 of 18 met" with the stacked bar, the check's source line, the tiles grouped by the spec's
  sections, and a legend (a key square, the count and the word per state present, "No PR covers these yet", and the corner note).
  Rig and agent screens: the one matched PRD is a **card** (the same header), its body three columns from 820px (Documents,
  Pull requests with the count, Criteria) and stacked below. Page edge gutter 20px. Page head: title at the left, Project and
  Branch links at the right.
- **ACs** are a wrapping grid of square tiles (just the number, file order; folded on the project screen, open on the rig
  and agent screens). Each AC has three separate states, shown side by side and never merged: its **verdict** (tile colour),
  its **comments** (corner marker) and the **spec level** (row: status incl. superseded/archived, "v5, approved v4"
  when the version is ahead of the approved one, and the delivery status labelled as the whole spec's, since it is not proof
  per AC). Verdicts come from `get_check_status` → `checks.conformance`, read by `state` first: `done`, `low` (line says
  "below the minimum <min>"), `stale`, `waived`, `not_required` with verdicts are used; `missing` ("Not checked against the
  spec"), `other_repository`, `not_applicable` (nothing per AC) and `not_linked` are not. Colours: met green (an AC in the spec
  that is neither in `unmet` nor `elsewhere`, and only when the check judged every AC: Caliber names the unmet ones only, so
  after a check of 2 of 76 the other 74 are plain "not checked", not green), violated red, missing grey with a red outline, unclear amber hatch, elsewhere
  blue ("in another PR"), unknown plain. The block's captions ("Counted over N checks", "Checked independently"), "Out of scope" summaries
  (never paths), and a note when the verdicts are for an older head ("from <sha7>, branch moved on"; colours kept). Without
  usable verdicts, an AC named by an open conformance finding is outlined red dashed ("probably violated, worked out from
  findings"); everything else is plain. Delivery never colours a tile. The legend names the source and only the colours
  present. Every view uses every check that counts toward the PRD: its deliverable's PRs (`get_deliverable`, merged ones
  too, whose branches are usually gone), plus on the rig and agent screens their branch's own check (first), and on the
  project screen local branches not among them. So an AC has the same colour on the project row (criteria bar and tiles), the
  rig and agent screens, the sheet and the reading view (which takes it from the page's tiles, or, on a page without
  grids, asks the plugin to work it out the same way: `act doc` with `checks`).
  A check counts when its `spec_key` (or the reply's `spec_set.key`) is the PRD or one of its tech specs and plans: Caliber
  checks a tech spec's PR against the PRD's criteria. Per AC the first check with a verdict wins (checks with verdicts
  first, open PR first, then newest), "in another PR" only when no check has a verdict. The row's state, wash and score
  cell are Caliber's coverage (`criteria` of the deliverable: "36 of 79 met", red with "N not met"), the numbers its
  deliverable page shows, once it has counted something (met or not met above 0); before that (a branch Caliber has not
  linked: "0 of 103") and on a rig whose own branch check has verdicts, the checks' state is. Tiles keep each check's
  detail; coverage is totals only, never which ACs, so when its met count differs from the tiles' the grid says so
  ("The checks here mark 63 met; Caliber counts 44"). The PR lookups are strictly additive: they run last, each failure in
  its own try, and only start within the first 5 s of the 10 s fetch, so one failing call never blanks the page. `verify_spec` is never called (it writes). Not done: the `since=` criteria diff
  ("changed since checked"), because the version the code was checked against is not known.
  Comments: `list_comments(state="all")` once per PRD; an AC with open criterion threads gets a corner marker (count when more than
  1; grey when all are outdated), "resolved only" shows nothing on the tile and "+n resolved" in the sheet. A tile's tooltip is
  `AC-n · state · comments · start of the text`; hovering a tile (or the first tap on touch, a second tap opens the sheet) shows a popover
  from the page's own embedded data (state word, the text, comments, the check's note; "Tap for details" on a compact page); a click opens a bottom sheet (Close, backdrop or Escape) with the state, Caliber's
  note, the full text with sub-items, open finding titles, and the open threads' comments (author, date, body capped at 1500
  characters, "(outdated)" marked). Bodies are data from Caliber, only ever set as text from an escaped JSON blob.
- **Work** (project screen): under each PRD, the host's local branches that match it (the rig screen's rules applied to the
  branch name, `feature/<key>` decisive) from `git for-each-ref refs/heads` and `git worktree list --porcelain`: branch,
  worktree folder, last commit age, a Caliber assure link, and the rigs running there. Rigs come from
  `rig ps --nodes -A --full --json` (read-only, 5 s timeout): a seat belongs to the deepest worktree its cwd is in; shown
  as rig name, agent count, running or stopped. No `rig` CLI or a failure: no rig lines, nothing else. With a token,
  each branch's `get_check_status` adds "PR #n" (link to github.com/<repo>/pull/n), the check label and state, and the
  assure link goes to the PR; at most 6 branches are checked and the page says how many were left out.
- **Rig and agent screens:** the PRD pinned for the rig, else the one the rig name (`PR_RIG`) and the branch match (on
  the agent screen the branch is the agent's own: git in `PR_CWD`, so a worktree agent has its own), with its ACs open,
  plus that branch's check, PR link and findings. Matching (below) is by name first, then fuzzy on the specs' text, and
  also against PRDs only Caliber has (their text is fetched with `read_spec` for the ACs). Below it, folded, the other
  PRDs with a **Pin** button each (open when the match was a fuzzy guess). No match: "No PRD matches rig …" and every PRD
  with its Caliber status, closest first, each with Pin.
- **Pins:** Pin (with the app's bridge; `act pin` with `{key}`, an empty key unpins; rig and agent screens only, a PRD of
  this repo only) saves the PRD for this rig in `~/.config/pocketrig/caliber-pins.json`, keyed by the repo (its main
  checkout, so all worktrees share it) and the rig name (the branch when there is no rig). A pin wins over any match. The
  page moves the row to the top at once (DOM only, no HTML is written); pull down to refresh and the pinned PRD is drawn as
  the rig's. The file is outside the plugin folder, so installs and updates never touch it.
- **From the server** (with a token): per spec, status, open comments (`open_threads`) and the portal link; the PRD's
  delivery status as a 5-step bar (not started, in progress, implemented, deployed, verified). On the rig screen also the
  branch's check state, the open code findings, and the ACs named by open `conformance` findings, marked on the AC with
  the finding's title. Caliber has no per-AC coverage, so nothing is called "covered".

Nothing linked (no `caliber:start` block, no `caliber.project` config, no `.caliber/specs/`): "Not a Caliber project".

## v18: statuses, the mini grid, criteria, the reading view

- **Statuses come from Caliber, all of them.** One `get_project(specs=true)` gives every spec's status, version, approved
  version and delivery. Before, `read_spec` was called for the first 12 specs only and the rest showed the local file's
  frontmatter, which drifts: on multipluscard 9 of 28 local statuses were wrong (Banners, Catalogues and Log-in shown in
  review though approved; Account Sharing, Profile & Settings, Store Locator and Test Mode shown approved though a newer
  version is in review), delivery was missing past the 12th, and the board put those under "not started". `read_spec` is
  now only a fallback for a spec `get_project` does not list. Open comment counts come from `list_comments` (up to 40 specs,
  PRDs first), counted from the threads themselves.
- **Specs only Caliber has** (not synced to `.caliber/specs` yet: 8 on multipluscard, e.g. Impersonation, Onboarding
  tooltips, Challenges tech) get rows too, marked "not in the repo yet"; a `<prd>-tech` / `-plan` key is placed under its
  PRD. They open in the viewer from Caliber.
- **Mini grid:** a collapsed PRD row shows one 6px square per AC in the tile colours, under the meta line.
- **Criteria:** the extraction was checked against all 16 multipluscard PRDs: every `- **AC-n**` definition is found (1,233),
  nothing else is taken, cross-references to other PRDs are left out. The display was the problem: on a compact page the
  sheet had no text at all, and elsewhere it was stripped of formatting. Now the sheet shows the AC's section and its text
  formatted (bold, code, links, sub-items); on a compact page it loads the AC from the latest text through `act`. The full
  grid has the section names as labels between the tiles.
- **Reading view:** a 720px reading column with the title as a heading, 15px text, sections with hairlines, ACs as items with
  a mono label, quiet tables. Threads sit under their AC or heading; at 1120px and wider they are margin notes beside it.
  The text a thread quotes is highlighted (tap it to find the note). No more "+ Comment" on every heading: **select text and
  tap Comment**. The comment goes on the AC the selection is in, else the section above it, else the whole spec, with the
  selected text quoted at the top ("> …"), because `add_comment` anchors to a section, a criterion or the spec, not a text
  range. Such quotes are shown and highlighted like Caliber's own text threads. "Comment on the spec" stays in the
  discussion box.

## Reading and discussing a spec (v16)

In the app (which gives the page its `act` path) a tap on a row's title, a TECH or PLAN row, or **Open in PRD** in an AC's
sheet opens that spec in the tab, over the list; ‹ Back or Escape returns. Without the app's path (an older app) the same taps
open Caliber in the browser, as before.

- **Tabs:** the family as tabs: PRD, its tech specs, then the plans of those (`kind: plan`, parent the tech spec or the PRD).
  Plans are now PLAN rows inside their PRD on the list, not rows of their own.
- **Head:** kind, key, version ("v5, approved v4" when ahead), status pill, description; Delivery (5-step bar, status, its
  version, who and when, the delivery note); Parent ("written against v2, now v3" in amber when the parent moved on); PRs
  (number, state, check, title, link); Related specs (tap to open); Tags; Source ("Caliber, latest text" with the time, or
  "Local file" and why). Contents: the h1-h3 outline with open-thread counts, tap to jump.
- **Text:** the latest text from `read_spec` (its draft when there is one), else `.caliber/specs/<key>.md`. Markdown is parsed
  on the host side code (`mdParse`, sent to the page) into a tree and built with `textContent` only: headings, paragraphs,
  lists (nested), tables, code, quotes, rules, bold, italic, code spans, links (http(s) only, they open in the browser).
- **Threads where they belong:** `list_comments(state="all")`: a criterion thread under its AC, a section or text thread under
  the heading it names (exact, or without the section number), its quote shown. Open ones are expanded; resolved ones fold
  into "n resolved". The rest (the whole spec's, and those whose section or AC is no longer in the text) are in Discussion
  at the top. A thread shows author, "agent" when posted through MCP, date, body, "outdated · vN", and a link to it in Caliber.
- **Comment:** "+ Comment" beside every heading and AC, and "+ Comment on the spec" (`add_comment` with anchor section,
  criterion or spec). **Reply** under each open thread (`reply_comment`). **Resolve** takes two taps, the second is the
  person's confirmation (`resolve_comment` with `user_confirmed: true`). After each, the threads are read again and drawn
  in place; the scroll position and any unsent drafts stay. Caliber's error text is shown under the box when it refuses.
  Comments are posted as the token's owner, marked as an agent (MCP).
- **Without a token** the text is the local file, no threads, and the page says to add one. **Caliber unreachable:** the
  local file, and "Comments need Caliber".
- **Size:** a doc's answer is kept under 240 KB (the tab cap is 256 KB): resolved bodies shrink first, then open ones, then
  the text is cut with a note. A project page over 240 KB (the multipluscard repo with 16 PRDs and 1,218 ACs printed 840 KB,
  which the app cut off) is drawn compact: tile tooltips without the AC text and the sheet's text replaced by **Open in
  PRD**; if still too big, without the AC grids and a note. Small projects get the full page as before.

### The `act` requests

`node caliber.mjs act` with `PR_ACTION` and `PR_ARGS`. `doc {key}` → the doc JSON; `comment {key, body, anchor}`,
`reply {key, thread_id, body}`, `resolve {key, thread_id}` → `{key, threads}`. Keys must be plain (`[\w.-]`), thread ids
`[\w-]{1,64}`, bodies 1-10 000 characters, an anchor that is not a valid section or `AC-n` becomes the whole spec. Failure:
exit 1 with Caliber's words or one of ours on stderr, never a transport error's text.

## Server access

The person adds a Caliber project token (Connect tab in Caliber) in Settings > Plugins > Caliber (manifest `secret`). The
app passes the file as `PR_SECRET_FILE`; the plugin reads that file and nothing else (never `~/.claude.json`). Mode must be 600.

- The token can do more than read and comment, so the guard is in code: `send()` refuses any request not in a frozen
  allowlist: `initialize`, `notifications/initialized`, and `tools/call` of `get_project`, `read_spec`, `get_check_status`,
  `list_findings`, `list_comments`, `get_deliverable`; on the `act` path only, also `add_comment`, `reply_comment` and `resolve_comment`. The tab itself never
  opens the comment path, nor does `act doc`. The self-test checks that `save_spec`, `approve_spec`, `set_delivery_status`,
  `set_spec_status`, `check`, `fix`, `file_bug`, attachments and the comment tools outside `act` are refused.
- Calls carry `project=<slug>`: `read_spec(key)` per PRD and tech spec shown (in parallel, at most 12; the page says how
  many were left out), and on the rig screen `get_check_status(head_branch, head_sha, base_branch)` (also once per matched branch on the project screen; `get_deliverable(key)` per PRD shown (all on the project screen and in the rig's no-match list, the matched one on the rig and agent screens) and `get_check_status(pr_number, repo)` for its PRs, at most 40, round-robin over the PRDs, open then newest merged; `read_spec` for a matched PRD only Caliber has) then, when it has a
  PR, `list_findings(pr_number, status="counts_as_open", kind="code")`. Only status, delivery, open_threads and url of
  a spec, the check label, and finding titles and AC numbers are kept on the list page. Evidence and paths are never shown.
  The spec text, descriptions and comment bodies appear only in the document viewer, as text.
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
`catalogues`), and in words of 6 letters or more a typo of one letter changed, added or dropped (`challanges` ~ `challenges`;
swapped letters are two and do not). A text matches when the rig's words cover all of it (`home-screen` covers `home`) or share two words, so
`simple-design-review` does not match `design-system` on "design" alone. A `feature/<key>` branch is decisive. Exactly one
PRD must match.

When none (or several) does, a fuzzy pass (rig and agent screens only; the project screen's branch list keeps the strict
rules) scores each PRD family's text, PRD and tech specs, on the rig's words: a word of 5+ letters also stands for words
sharing its first max(5, length - 3) letters (`notif` → `notification`), rarer words weigh more (tf-idf) and the count is
per 1,000 words. Words like `fix`, `tests`, `design`, `chore` are dropped. The best is the guess when it scores 3+ and at
least twice the next ("Best guess for rig …, from the specs' text (impersonation)"); otherwise the PRDs are listed to pin,
closest first. On multipluscard: `fix/impersonation` → Impersonation (a PRD only Caliber has; Test Mode without the
catalog); `fix/failing-tests` and `chore/flutter-3-50-upgrade` → no guess.

## Not verified
- v16's comment actions have not been sent to the real server: the self-test drives them against a fake, and the viewer was
  checked in Chrome with real local specs and a real recorded `list_comments` reply behind a stand-in for the app. Posting
  writes to the team's real spec, so try it first on a spec you own.
- The `PocketRig` JavaScript channel was tested in widget tests with a stand-in web view, not on a device.

- Never run against the real server: the replies in the self-test are recorded from the answers file, not fetched.
  Whether the `project` argument and the head_sha/base_branch form of `get_check_status` are accepted as written is untested.
- The rig screen's branch is that of `PR_CWD` (the app should pass the first agent's cwd there).
- The app's html tab blocks `http(s)` link taps, so links do not open until the app hands them to the browser.

## Test

```sh
node caliber.mjs --self-test
PR_SCREEN=rig PR_RIG=my-rig PR_PROJECT=/path/to/repo node caliber.mjs > page.html
```
