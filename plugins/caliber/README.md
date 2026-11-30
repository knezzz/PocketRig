# Caliber plugin (v3, read-only)

An HTML page styled like the app (the app's colours, square corners, mono for keys and chips, light and dark) with what a
repo knows of its [Caliber](https://app.caliberhq.io) project. Tabs on `project`, `agent` and `rig`.

- **Project and agent screens:** each PRD as a card: title, status chip (draft / in review / approved), key, version,
  an Open link to its portal page, its tech specs (parent = that PRD) under it with status and link, and its
  acceptance criteria (`AC-n`) in a collapsed section. Briefs, plans and tech specs without a PRD follow in short lists.
  Header links: the project and the current branch's assure page.
- **Rig screen:** only the one PRD the rig matches, with its ACs open. The match scores the rig name (`PR_RIG`) and the
  project folder's branch against each PRD's key and title (lowercase word tokens; `app`, `rig`, `feature` and similar
  are ignored; `pop-ups` also matches `popups`); a tech spec's match counts for its parent. A tie or no hit shows
  "No PRD matches rig …" and lists the PRDs compactly.
- **Comments, progress, delivery** come from the Caliber server and show only when fetched: open comments per spec, an
  ACs-covered bar, and the delivery status. Without them the page shows no zeros.

Nothing linked (no `caliber:start` block, no `caliber.project` config, no `.caliber/specs/`): "Not a Caliber project".

## Server access (read-only token)

The person adds a read-only Caliber token in Settings > Plugins > Caliber (manifest `secret`). The app passes the file as
`PR_SECRET_FILE`; the plugin reads that file and nothing else (never `~/.claude.json`). Mode must be 600.

- Missing or empty: the local page plus a muted line asking for the token. Group/world readable: the file is not used and the
  page says so.
- Present: it calls `https://app.caliberhq.io/mcp` (Streamable HTTP JSON-RPC: `initialize`, `tools/list`, `tools/call`)
  with `Authorization: Bearer <token>`. In code only `list_comments` and `read_spec` can ever be sent, each only if
  `tools/list` offers it with a `key`/`spec_key`/`spec` argument. Nothing writes.
- 10 s budget. On any failure the page shows "Caliber unreachable"; error text is never printed, so the token cannot
  leak. Exit code is always 0.
- Parsing is tolerant: open comments are the non-resolved items of `list_comments`; delivery is `delivery_status` of
  `read_spec`; coverage uses `ac_covered` if `read_spec` returns it.

## Where it reads from

| Thing | Source |
|---|---|
| Directory | `PR_CWD` on the agent tab, `PR_PROJECT` on the project and rig tabs; then the git top level. |
| Slug | `git config --local caliber.project`, else the `<!-- caliber:start … -->` block (`/projects/<slug>` link or `project: <slug>`), else a spec's `resource` link. |
| Specs | `.caliber/specs/*.md` frontmatter (`key`, `kind`, `title`, `status`, `version`, `parent`, `resource`); `index.md` skipped. |
| ACs | Lines of a PRD that start with `AC-n`; `AC-n` inside a sentence is not one. |
| Branch | `git branch --show-current`. |

Every value from the files and the server is HTML-escaped; only `http(s)` links are made links.

## Not verified / guessed

- Never run against the real server: the tool argument names, and the shape of `list_comments` / `read_spec` replies, are
  guesses, tested only against recorded fake replies. AC coverage from findings (`list_findings` per PR) is not fetched.
- The block wording and AC line format are tolerant guesses (the example repo was not on the machine).
- The app's html tab currently blocks `http(s)` link taps (`pluginNavigation` with no page origin), so Open links do not
  open until the app hands them to the browser.

## Test

```sh
node caliber.mjs --self-test
PR_SCREEN=rig PR_RIG=my-rig PR_PROJECT=/path/to/repo node caliber.mjs > page.html
```
