# Caliber plugin rewrite: plan

Status: approved by the person on 2026-12-03, with today's per-AC rule kept and one token per project.
Evidence for the AC rule and the timings: `docs/caliber/per-ac-source.md` (data engineer, probed read-only on the real
multipluscard project, 2026-12-03).

## Goal

Open the Caliber tab and understand the project at a glance: every PRD with its specs, plans, status, delivery and PRs;
everything related to it; the open threads themselves; and every AC with its status. Every view shows the same numbers,
and they equal Caliber's own deliverable page.

## What Caliber gives us (the finding, short)

- **No read call says which ACs are met.** Totals are counts only (`get_deliverable.criteria`: met, of, not met,
  unclaimed). Per-AC data exists only in a PR's check (`get_check_status(pr).checks.conformance`), and it lists the ACs
  that are *not* met. "Met" is only "the rest", and the check does not say which spec version it judged.
- **Caliber's number can be reproduced:** an AC is met when a **merged** PR's check met it against text that is still
  current; the total covers the PRD plus its tech spec. Reproduced exactly on Home (44 of 77), pop-ups,
  notification-center and login-registration.
- **The plugin cannot always tell which ACs those are** without guessing the judged version. With no guessing it matches
  Caliber on **9 of 18** multipluscard PRDs. On the other 9 (Home among them) it can honestly show only the totals.
- `criterion_history`, `list_results` and `get_result` are empty for this project (no test runs). `list_findings` names
  ACs only in free text.

## The AC status rule (one rule)

1. **The number is Caliber's, everywhere.** "met N of M" (and "K not met") comes from `get_deliverable.criteria` on the
   project row, rig page, agent page, sheet and reading view. Nothing else is counted into it.
2. **The AC list is Caliber's latest text** (`read_spec.content`). The local `.caliber/specs` file is used only when
   Caliber is unreachable or there is no token, and the page says so. (This fixes Home's 69 vs 77.)
3. **Per-AC colour: today's rule, kept** (the person's decision, 2026-12-03: "we currently show them by AC and it works
   fine"). v22's `acVerdict`: every check that counts toward the PRD (the rig/agent page's own branch first, then the
   PRD's deliverable PRs, open and merged, checks with verdicts first, open first, newest first). Per AC the first check
   with a verdict wins: listed in `unmet` → violated, missing or unclear; listed in `elsewhere` → in another PR (only when
   no check has another verdict); not listed → met, only if that check judged every AC; otherwise no colour. What
   changes: it is applied to Caliber's latest AC list (not the stale local file), and it runs on the project page too
   (the PR checks now fit in the time budget, so the project page's grids are no longer grey).
4. **One line when tiles and number differ.** The same rule on every view gives every view the same tiles. When the
   tiles' met count differs from Caliber's `met` (Caliber counts only merged PRs and still-current text), the card
   says so in one line, e.g. "Checks mark 5 met; Caliber counts 44 (merged PRs only)". The number beside it stays
   Caliber's.
5. **Nothing else colours anything.** No check wash, no delivery wash, no "probably violated from findings". Delivery,
   stage and PR checks are their own pills.

**Request to Caliber** (the gap, worded in `per-ac-source.md`): return the per-AC result the deliverable page already
counts (`criteria.items: [{id, status, pr, checked_version}]`), and in a check, the judged spec version and the met ids.
With that, every PRD gets colours and rule 3-4 becomes "read Caliber's list".

## Data model: one object per PRD

Agreed between the data and page engineers (full text with sizes: "Agreed model" in `per-ac-source.md`). Every field
comes from one named call; missing data is `null` plus an entry in `errors`, never a guess. Lists come sorted and capped
with `more: N`. Pill colours (spec status, delivery, stage) come from one word-to-colour map in the view, so a word
always has the same colour; the only `tone` in the model is a PR check's, whose label is the result word.

```js
{
  key, title, status, version, url,                         // read_spec (get_project if read_spec fails)
  delivery: { status, version, note, by, at, tone },        // read_spec delivery fields
  stage: { label, next_action, tone },                      // get_deliverable
  specs: [{ key, kind, title, status, version, url }],      // get_deliverable.specs + get_project (tech specs, plans)
  links: { items: [{ title, url, kind }], more },           // read_spec.links (Figma etc.); url http(s) or null
  relations: { items: [{ key, title, connection, note }], more },  // read_spec.relations (required_by, relates_to + note)
  prs: { items: [{ repo, number, title, url, state, merged_at, spec, check: { label, tone, blocking } }], more },
                                                            // get_deliverable.tracks[].prs; open first, then newest merged
  branches: { items: [{ name, sha, worktree, rigs: [rigName] }], more },  // local git + `rig ps` (as today)
  threads: { open, total, more, items: [{ id, url, anchor: { ac } | { section }, outdated, open, count,
                                          last: { author, at, text } }] },  // list_comments(state: all); text ≤ 280, as text only
  totals: { met, of, not_met, unclaimed },                  // get_deliverable.criteria: the only numbers any view shows
  acStrip: 'mmvxue-…', acIds: ['AC-1', …], acSections: [{ label, from }],
                       // one char per AC: m met, v violated, x missing, u unclear, e in another PR, - no verdict
  acs: [{ id, text, status, source, note }] | null,         // full text on the rig/agent page's PRD only; reader loads it on tap
  acsNote,                                                  // e.g. 'Checks mark 5 met; Caliber counts 44 (merged PRs only)'
  textSource: 'caliber' | 'local',
  errors: [{ call, label }]                                 // printable label ('comments unavailable'), never error text
}
// rig and agent pages also get pinCandidates: [{ key, title }] for "Not this one?"
```

## Calls and time

Measured on multipluscard (18 PRDs, 40 PRs): `get_project` 0.3 s; `read_spec` ×18 in parallel 1.9-2.7 s;
`get_deliverable` ×18 1.1 s; `list_comments` 0.5 s each; `get_check_status` ×40 2.9-5.6 s.

Waves: (1) `get_project`; (2) per PRD `read_spec` + `get_deliverable` + `list_comments` together; (3)
`get_check_status` for the deliverables' PRs (open and merged, newest first, capped so the wave ends by 8 s; the page
says how many were left out), plus the rig/agent page's own branch. Expected 6-8 s, under 10 s. Each call in its own try with a deadline; a failed call empties its fields and adds to `errors`; the page is
always drawn. No new tools join the allowlist: all of these are already in `READ_TOOLS`, and the comment tools stay on the
`act` path only.

## Pages

### Project page

Phone (390-430 px), one column, one card per PRD, grouped by delivery status:

```
multipluscard                              18 PRDs
─ IMPLEMENTED · 4 ──────────────────────────────
Pop-ups                                  ▸
pop-ups · v6 · [Approved] [Implemented]
▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▯▯▯ …   83 of 91 met · 8 not met
TECH · PLAN · Figma · #89 merged ✓ · 2 threads

Home                                     ▸
home · v11 · [Approved] [Implemented]
▮▮▮▮▮▯▯▮▮▮▯▯▯▯▯▯▯▯ …   44 of 77 met
Checks mark 5 met; Caliber counts 44 (merged PRs only)
TECH · PLAN · #108 open ✓ · feature/home (rig ui) · 3 threads
```

- Title on its own line, pills wrap under it: nothing runs off the right edge at 390 px.
- The AC strip is one small square per AC in the rule's colours, the same tiles as the rig page and the sheet.
- Unfolded (tap): **Related** (tech spec, plan, related specs with Caliber's relation note, links like Figma),
  **Work** (PRs with their check, local branches, worktrees, rigs), **Threads** (each open thread: who, on which AC or
  section, the latest words in two lines; tap opens the reading view at it), **ACs** (tiles by section, tap opens the
  sheet with text, status and its source check).
- In a group: running rig first, then open PR, then title.

Wide (1200 px): the same list; an unfolded PRD puts Related, Work and Threads in three columns over the full-width AC grid.

Size: the project page carries no AC text (1,217 ACs would be 290 KB), only the strip, ids and sections, about 80 B to
1 KB per PRD, plus about 17 KB of links, relations and PRs for all 18. An AC's text loads on tap through `act doc`.

### Rig and agent pages

The matched (or pinned) PRD's card at the top, unfolded, plus its own branch's check line. Below it, "Not this one?"
lists every other PRD on one line with a **Pin** button (today this section is empty). The agent page uses the agent's
own branch (`PR_CWD`). Matching and pins work as today.

### Reading view and `act`

Kept: doc, comment, reply, resolve. It takes AC status and totals from the same model, so an AC looks the same there.

## Structure

Still one file run by plain `node`, no dependencies, in three layers: **fetch** (waves, deadlines, errors), **model**
(builds the PRD objects; pure; tested against recorded replies), **view** (HTML from the model only). `send()`, the
allowlist, token reading (mode 600), escaping and `act` keep their code; any diff to them goes to the code reviewer.
Fixtures in the self-test are made-up data in the recorded shapes, never client text.

## Cut

- Check wash, delivery wash, coverage colours, "probably violated from findings", the "AC list differs from the checked
  one" message (the AC list is now Caliber's own).
- Guessing which version a check judged.
- Colouring tech-spec ACs separately (the tech spec's count is in Caliber's total; its ACs are listed but plain).
- Fuzzy matching changes and pin changes: kept as they are.

## Decisions (the person, 2026-12-03)

1. **AC rule:** keep today's per-AC rule from the checks (rule 3 above).
2. **Tokens:** one token per project. The secret file may hold one `slug token` line per project; the plugin uses the
   line for the repo's slug (a single bare token still works as today). Mode 600 stays; the token is never printed.
   Code-reviewed. The person adds the mmodra and proxy-retail tokens in Settings > Plugins > Caliber; until then QA
   compares multipluscard only.
3. **Plan approved** to build.

## Verification

- `node plugins/caliber/caliber.mjs --self-test`; `flutter test test/plugin_tab_test.dart test/plugins_test.dart`.
- QA renders the project page (and rig and agent pages from the multipluscard worktrees) at 430 px and 1200 px, light
  and dark, times it (< 10 s), checks size (< 240 KB), and compares every PRD's met/of with `get_deliverable`. Pages and
  screenshots stay out of git. modra and install-reports only once their tokens exist.
- Design reviewer reads the screenshots; code reviewer reads every diff touching `send()`, the allowlist, the token,
  escaping or `act`.
- Then `plugin.json` version bump and a README that describes the plugin as it is.
