# Caliber plugin (v1, read-only)

Shows what a repo knows locally about its [Caliber](https://app.caliberhq.io) project, in a `project` and an `agent` tab:

- the project slug, with links to the project and to the current branch's assure page;
- the specs in `.caliber/specs/`, grouped by kind (PRD, brief, tech spec, plan): title, key, status, version, parent,
  and a link to the spec's portal page (`resource`);
- for each PRD, its acceptance criteria (`AC-1 …`).

Nothing linked (no `caliber:start` block, no `caliber.project` config, no `.caliber/specs/`): the tab says
"Not a Caliber project".

## Where it reads from

| Thing | Source |
|---|---|
| Directory | `PR_CWD` on the agent tab (a worktree shows its own branch), `PR_PROJECT` on the project tab; then the git top level. |
| Slug | `git config --local caliber.project`, else the `<!-- caliber:start … -->` block in `CLAUDE.md` or `AGENTS.md` (a portal `/projects/<slug>` link, or `project: <slug>`), else a spec's `resource` link. |
| Specs | `.caliber/specs/*.md` frontmatter (`key`, `kind`, `title`, `status`, `version`, `parent`, `resource`); `index.md` is skipped. |
| ACs | Lines of a PRD that start with `AC-n` (list item, heading or bold). `AC-n` inside a sentence is not a criterion. |
| Branch | `git branch --show-current`. |

It never calls the Caliber server and never reads any token or `~/.claude.json`. It writes nothing.

## Left out

Live check status, findings, AC coverage from findings, delivery status, and actions (Check, Fix, Open PR). They need the
Caliber server and the person's OAuth sign-in, which is a separate decision. Writing to Caliber needs the person's yes
for each write.

## Guessed, not seen

The block's exact wording and the AC line format were not available to the author (the example repo was not on the
machine), so the slug and AC detection are tolerant guesses: they work from a `/projects/<slug>` link or
`project: <slug>`, and from the AC patterns above. The base project link (`/projects/<slug>`) and an unencoded `/` in the
branch link are also guesses. If a repo shows the wrong slug or no ACs, check those first.

## Test

```sh
node caliber.mjs --self-test
PR_SCREEN=project PR_PROJECT=/path/to/repo node caliber.mjs
```
