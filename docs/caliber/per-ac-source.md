# Caliber: where per-AC status comes from

Data engineer's finding, 2026-12-03. Probed read-only on the real `multipluscard` project with the installed plugin token
(through the plugin's own `send()` and allowlist) and with the Caliber MCP for the tools the allowlist refuses. No write
tool was called. Raw replies (they contain client text) are in `/private/tmp/caliber-probe/raw/`, outside git. The probe
scripts are next to them (`probe.mjs`, `full.mjs`, `rule.mjs`).

## Short answer

- **No read call returns a list of which ACs are met.** Every total Caliber gives (`get_deliverable.criteria`,
  `read_spec.pull_requests.criteria`) is a count only.
- **Per-AC verdicts exist only per PR check**, in `get_check_status(pr_number).checks.conformance`. They list the ACs
  that are *not* met (`unmet[]`) and the ACs left to another PR (`elsewhere[]`). Met ACs are not listed. You get them
  only as "all judged ACs minus the listed ones".
- **Caliber's own number can be reproduced.** It is the union, over the PRD's **merged** PRs, of the ACs each check
  found met, counting an AC only while its text is the same as in the latest spec version. This gave exactly 44 of 77
  on Home (with the v4 text PR #73 was judged against) and exact matches on pop-ups, notification-center and
  login-registration.
- **The plugin cannot always do this,** for two reasons. A check does not say which spec version it judged. A check
  that judged only some ACs (for example 3 of 91) does not say which. With one rule and no guessing, the plugin matches
  Caliber's met count on **9 of 18** multipluscard PRDs. On the other 9 it must show Caliber's totals and say that
  Caliber does not say which ACs they are.
- **Use `get_deliverable.criteria` for every number.** That is what Caliber's deliverable page shows. It covers the PRD
  and its tech spec. `read_spec.pull_requests.criteria` covers the PRD only and differs on 6 of 18 PRDs.

## What each read tool gives per AC

| Call | Per AC? | What it gives | Time (one call, parallel burst) |
|---|---|---|---|
| `get_project {specs:true}` | no | key, kind, title, description, status, version per spec. No criteria, delivery or PRs. | 0.25-0.3 s |
| `get_deliverable {key}` | no | `criteria {met, of, not_met, unclaimed}` for PRD + tech spec; `tracks[].prs[]` (number, title, url, state, check, blocking, merged_at, spec); `stages`, `attention`, `next_action`, `open_threads`, `specs[]` (key, kind) | 0.2-1.1 s; 18 in parallel 1.1 s |
| `read_spec {key}` | no | `content` (latest text), `links`, `relations`, `open_threads`, delivery fields, `pull_requests {count, open, merged, pull_requests[] {repo, number, state, check, url}, criteria}`. `criteria` covers this spec only. | 0.3-1.0 s; 18 in parallel 1.9 s |
| `read_spec {key, since: n}` | ids only | `changes.summary.criteria {added[], removed[], changed[]}`: AC ids whose text changed since version n | 0.7 s |
| `get_check_status {pr_number}` | **yes, partly** | `checks.conformance` (shape below). No spec version. | 0.45-1.25 s; 40 in parallel 2.9 s |
| `list_findings` | no | code and security audit findings. AC ids appear only in free text. | 0.6 s |
| `list_comments {key}` | n/a | threads with anchor (`criterion` AC id, or a section) | 0.5 s |
| `criterion_history` (MCP) | would be | empty for every AC tried (home AC-19, login-registration AC-8, maestro-e2e-plan AC-1): "No run has a result for this criterion yet." | n/a |
| `list_results` / `get_result` (MCP) | would be | `list_results run=1` → `not_found`. multipluscard has no test runs. | n/a |

The conformance block of a check:

```json
{
  "spec_key": "home",                 // the key the PR is linked to; for a *-tech PR the verdicts still cover the PRD's ACs
  "state": "not_required",
  "score": 91,
  "verdicts": { "met": 63, "violated": 2, "missing": 0, "unclear": 4, "elsewhere": 0 },
  "unmet":     [ { "id": "AC-69", "status": "violated|missing|unclear", "criterion": "<AC text as judged>", "note": "..." } ],
  "elsewhere": [ { "id": "AC-1", "criterion": "...", "note": "Delivered by PR #74 ..." } ],
  "check_id": "...", "head_sha": "...", "independence": "reported", "min": null
}
```

A check with no verdicts has only `{spec_key, min, state}` (multipluscard #29, #30, #31, #74, #99). PR #106 has
`not_asked_for` and no verdicts.

## How Caliber gets its numbers (reproduced)

| PRD | Caliber (`get_deliverable`) | Reproduced as |
|---|---|---|
| home | 44 of 77 | #73 judged v4 (69 ACs) and met 63; #108 judged 77 and met 5. 44 = the met ACs whose v4 text equals the v11 text, plus #108's 5. Without the version rule you get 63. |
| notification-center | 91 of 92 | union of met over its 7 merged PRs |
| pop-ups | 83 of 91 | #89 (a `pop-ups-tech` PR, judged the PRD's 91 ACs) |
| login-registration | 36 of 79, not_met 1 | union of met over #59, #81 and #96 gives 36. not_met: #96 lists AC-8 and AC-35 as `missing`, and no other check meets them. That is 2, but Caliber says 1. **Not explained.** |
| profile-settings | 4 of 119 | PRD 1 of 116 + `profile-settings-tech` 3 of 3 |
| test-mode | 9 of 48 | PRD 6 of 45 + tech 3 of 3 |
| account-sharing | 2 of 76 | PRD 0 of 74 + tech 2 of 2. `read_spec` on the PRD says 0 of 0 (its "of" counts only judged ACs). |
| banners, coupons | 0 of 54, 0 of 91 | only open PRs have verdicts (#113, #111), and open PRs do not count |

So Caliber's rule is: **met = in at least one merged PR's check, judged met against text that is still current; the
total covers the PRD and its tech spec's ACs.**

## The one rule the plugin can apply honestly

Per PRD, from its merged PRs' checks (`get_check_status(pr_number)`):

1. A check is **usable** when its verdict total equals the current number of ACs it covers, so it judged every AC.
   Its met ACs are then the current AC ids minus `unmet[]` and `elsewhere[]`.
2. Per AC: **met** if any usable check met it. **Not met** if a usable check lists it as `violated` or `missing` and
   none met it. **Unclear** if it is listed only as `unclear`. Otherwise **no verdict**.
3. **Self-check:** the derived met count must equal `get_deliverable.criteria.met`, and the AC count must equal `of`.
   If both match, the page colours each AC. If not, the page shows Caliber's totals ("44 of 77 met") and the line
   "Caliber does not say which ACs", and every AC is shown without a status colour. It never shows colours that
   disagree with the number next to them.

Every view takes its numbers from `get_deliverable.criteria`, so the project row, rig page, agent page and sheet
show the same number as Caliber's page.

On multipluscard today this colours 9 PRDs (preporuka-za-tebe, onboarding-tooltips, impersonation, e-stickers,
challenges, banners, pop-ups, catalogues, notification-center). It shows totals only for 9: home, partner-offers and
login-registration (an older-version check), and test-mode, bonus-euro-transfers, account-sharing, profile-settings,
store-locator and coupons (tech-spec ACs, or subset checks such as #111 3 of 91, #92 3 of 45, #62 1 of 59, #60 2 of
74, #55 3 of 116).

Two possible extensions are not in the rule:

- **Tech-spec ACs:** the same rule on the tech spec's own ACs would let `of` match for PRD + tech. That costs one more
  `read_spec` per tech spec. Test-mode's tech spec has 3 ACs in Caliber's count, but the plugin's local `criteria()`
  parser finds 4. The parser must match Caliber's count before this can work.
- **Older-version checks:** you could find the version a check judged by trying `read_spec {version}` until the AC
  count and the `unmet[].criterion` texts match, then use `read_spec {since}` for the changed ids. That makes Home exact
  but adds a guess and up to one call per version. It is not worth it before Caliber says which version a check judged.
  Also, comparing a check's `unmet[].criterion` with the spec text is noisy: markdown and truncation differences flag
  "changed" on texts that did not change.

## Request to Caliber (the gap)

> For each spec, please return the per-AC result your deliverable page already counts, for example in
> `read_spec.pull_requests.criteria` or `get_deliverable`:
> `criteria.items: [{ id: "AC-12", status: "met" | "not_met" | "unclear" | "unclaimed", pr: 73, checked_version: 4, current: true }]`.
> Also, in `get_check_status.checks.conformance`, please return the spec version the check judged
> (`spec_version`) and the ids it found met (`met: ["AC-1", ...]`), so that a check that judged only some ACs can be read.
> Today the totals are counts only, a check lists only the ACs that are not met, and it does not say which version it
> judged. A client cannot reproduce your 44 of 77 on Home without guessing.

Also unexplained: login-registration `not_met: 1` while #96 lists 2 ACs as `missing` (AC-8 and AC-35, both with
current text, neither met elsewhere).

## Time

Full read of multipluscard (18 PRDs, 40 PRs), one MCP session, through `send()`:

| Step | Elapsed |
|---|---|
| initialize | 0.56 s |
| get_project | 0.81 s |
| read_spec ×18 in parallel | 2.72 s |
| get_check_status ×40 in parallel | 5.62 s |

`get_deliverable ×18` in parallel takes 1.1 s, and `list_comments` about 0.5 s each. Suggested waves: `get_project`,
then `read_spec` + `get_deliverable` + `list_comments` per PRD together, then `get_check_status` for merged PRs only.
That is about 6-7 s, inside 10 s, with every call in its own try. One `read_spec` (coupons) returned nothing in an
18-way burst and worked on retry. A failed call happens, so it must leave its PRD with fewer fields, not blank the page.

## Blocker: the other two projects

The installed token (`~/.config/pocketrig/secrets/caliber`) is a **project token for multipluscard only**:
`project_mismatch: this token is for project multipluscard, not mmodra` (and the same for `proxy-retail`, which is
flutter-install-reports' project). The MCP sign-in on this Mac lists only mloterija, multipluscard and
self-care-mobile-app-moj-e-on. So neither the plugin nor QA can read mmodra or proxy-retail. The person needs to
install a token per project (or one that covers several). The plugin should then pick the token by project slug.
Until then, those two pages can be checked only with local `.caliber/specs`, and their numbers cannot be compared with
Caliber's.


## Agreed model: one object per PRD (data + page, 2026-12-03)

Plain JSON, built by plain functions. Every field is filled from one named call. When data is missing, the field is
`null` and the reason goes in `errors[]`; nothing is guessed. Every list is already sorted and capped, with
`more: N` for the ones left out. Every colour comes as one `tone` field (`ok | warn | bad | none`), decided here,
so the view has one colour rule and does not work out its own.

```js
{
  key, title, status, version, url,                         // read_spec (get_project when read_spec fails)
  delivery: { status, version, note, by, at, tone },        // read_spec.delivery_*
  stage: { label, next_action, tone },                      // get_deliverable.stages / next_action / attention
  specs: [{ key, kind, title, status, version, url }],      // get_deliverable.specs + get_project (tech_spec, plan)
  links: { items: [{ title, url, kind }], more },           // read_spec.links; url is http(s) or null
  relations: { items: [{ key, title, connection, note }], more },  // read_spec.relations (required_by, relates_to + note)
  prs: { items: [{ repo, number, title, url, state, merged_at, spec,
                   check: { label, tone, blocking } }], more },   // get_deliverable.tracks[].prs; open first, then newest merged
  branches: { items: [{ name, sha, worktree, rigs: [rigName] }], more },  // local git + rig state
  threads: { open, total, more,                             // list_comments (state: all)
             items: [{ id, url, anchor: { ac } | { section }, outdated, open, count,
                       last: { author, at, text } }] },     // open first, then newest; last.text ≤ 280 chars, set as text only
  totals: { met, of, not_met, unclaimed },                  // get_deliverable.criteria: the only numbers any view shows
  acStrip: 'mmu-n…',                                        // one char per AC in spec order: m met, n not met, u unclear, - none
  acIds: ['AC-1', …],                                       // same order as acStrip
  acSections: [{ label, from }],                            // section label and the index in acIds where it starts
  acs: [{ id, text, status, source }] | null,               // full text: only on the rig/agent page's PRD; null on the project page
                                                            // (reader/sheet loads it on tap through the existing read path)
  perAc: 'shown' | 'totals_only',                           // the self-check above; 'totals_only' → acStrip is all '-'
  acsNote,                                                  // e.g. 'Caliber counts 77 ACs, the text has 75' or
                                                            // 'Caliber does not say which ACs'; the view prints it instead of a second number
  textSource: 'caliber' | 'local',                          // 'local' = Caliber unreachable, the page says so
  errors: [{ call, label }]                                 // label printable as is, e.g. 'comments unavailable'
}
```

Page level (rig and agent screens): `pinCandidates: [{ key, title }]`, the PRDs to offer under "Pin a PRD", so that
section is never empty.

Size, measured on multipluscard: 1,217 ACs hold 290 KB of text, and still 135 KB when capped at 120 characters. So the
project page carries no AC text, only `acStrip`, `acIds` and `acSections`, at about 80 B to 1 KB per PRD. The rig and
agent page carries full text for its one PRD (at most about 30 KB). Links, relations and PRs together are about 17 KB
across all 18 PRDs.
