# Caliber plugin (v12, read-only)

An HTML page styled like the app (the app's colours, square corners, mono for keys and chips, light and dark) with what a
repo knows of its [Caliber](https://app.caliberhq.io) project. Tabs on `project`, `agent` and `rig`.

- **Project screen:** a board. Columns by the PRDs' delivery status (not started, in progress, implemented, deployed,
  verified) when the server data is there, else by spec status (draft, in review, approved); each header shows its count
  and the line above says which. Every PRD, brief and plan is a card (kind tag on the non-PRD ones; tech specs stay inside
  their PRD's card). Within a column: running rig first, then open PR, then title. Empty columns are a thin header. Wide
  panel: columns share the width (min 200px, card rows wrap; scrolls sideways only below that); phone: ~280px columns in a sideways
  scroll with the next column's edge showing. A rig working on a PRD shows under its title: state dot, rig, "2 of 3
  running" (or stopped), branch, PR link; no rig, no line.
- **Project and agent screens:** each PRD as a card: title, status chip (draft / in review / approved), key, version,
  an Open link to its portal page, its tech specs (parent = that PRD) under it with status and link, and its
  acceptance criteria (`AC-n`) in a collapsed section. Briefs, plans and tech specs without a PRD follow in short lists.
  Header links: the project and the current branch's assure page.
- **ACs** are a wrapping grid of square tiles (just the number, file order; folded on the project screen, open on the rig
  and agent screens). With Caliber's check verdicts (`get_check_status` → `checks.conformance`, branch checks only, no extra
  calls) a tile is green = met, red = violated, amber = missing, hatched = unclear; an AC not in `unmet` counts as met.
  Above the grid: "24 met · 3 violated · 2 missing · 1 unclear · score 75", an "Out of scope" line (summaries only, never
  paths), and notes when the verdicts are for an older commit than the branch head ("Checked at <sha>, branch moved on", tiles
  muted) or the counts differ from the local AC list. Rig and agent screens use their branch's check; the project screen the
  check of the PRD's branch whose `spec_key` is that PRD (open PR first, then newest). Without verdicts (`not_linked`, no
  token) the colour is derived instead: red = named in an open conformance finding, green = delivery implemented or later,
  grey otherwise; the legend says which source. `verify_spec` is never called (with verdicts it writes). A tile's
  tooltip is `AC-n · state · start of the text`; a tap opens a bottom sheet (Close, backdrop tap or Escape closes) with the
  status and Caliber's note, full text, sub-items and open finding titles. With a token, a tile with open comment threads on that AC
  (`list_comments`: `kind` criterion, `status` open; resolved and text threads do not count) gets an orange corner marker
  (with the count when more than 1), and the sheet shows the count with a link to the spec. The sheet also lists that AC's open criterion threads with each comment's author, date and body (capped at 1500 characters, then "more in Caliber"), and "+n resolved"; bodies are data from Caliber, only ever set as text. The sheet is built with `textContent` from a JSON blob whose `< > &` are escaped.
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
- The app's html tab blocks `http(s)` link taps, so Open links do not open until the app hands them to the browser.

## Test

```sh
node caliber.mjs --self-test
PR_SCREEN=rig PR_RIG=my-rig PR_PROJECT=/path/to/repo node caliber.mjs > page.html
```
