// Caliber tab: what a repo has of its Caliber project, as an HTML page styled like the app.
// Local: the `<!-- caliber:start -->` block in CLAUDE.md / AGENTS.md (or `git config --local caliber.project`) and
// `.caliber/specs/*.md`. Server (only with the plugin secret in PR_SECRET_FILE): read tools, see ALLOWED below.
// Node 22, no dependencies.
//   node caliber.mjs              run as the tab (env PR_SCREEN, PR_CWD, PR_PROJECT, PR_RIG, PR_SECRET_FILE)
//   node caliber.mjs --self-test  check against generated fixtures and recorded replies (no network)
import { execFile, spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { basename, dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const PORTAL = 'https://app.caliberhq.io';
const MCP = `${PORTAL}/mcp`;
const BLOCK = /<!--\s*caliber:start[^>]*-->([\s\S]*?)<!--\s*caliber:end\s*-->/;
const STOP = new Set(['app', 'rig', 'feature', 'feat', 'fix', 'the', 'and', 'for', 'of', 'to', 'in', 'a', 'main', 'master', 'wip', 'new', 'v1', 'v2', 'tech', 'technical', 'spec', 'specification']);
const STEPS = ['not_started', 'in_progress', 'implemented', 'deployed', 'verified'];
const MAX_SPECS = 12; // read_spec fallbacks per page (only for specs get_project did not list)
const MAX_COMMENTS = 40; // list_comments per page, PRDs first
const MAX_BRANCHES = 6; // branch checks per page
const PR_PHASE_STARTS_BEFORE = 5000; // ms into the page's 10 s: later than this the deliverables' PR checks are not started
const MAX_PR_CHECKS = 40; // checks of the deliverables' PRs per page: each PRD's newest first, round-robin, open PRs before merged

const git = (dir, ...args) => {
  const r = spawnSync('git', ['-C', dir, ...args], { encoding: 'utf8' });
  return r.status === 0 ? r.stdout.trim() : '';
};

/** `key: value` lines between the first two `---` lines. Quotes are stripped, ` # comment` and `null` dropped; arrays stay text. */
export function frontmatter(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---/.exec(text);
  if (!m) return null;
  const out = {};
  for (const line of m[1].split(/\r?\n/)) {
    const kv = /^([A-Za-z_][\w-]*):\s*(.*)$/.exec(line);
    if (!kv) continue;
    let v = kv[2].trim();
    if (!/^["'\[]/.test(v)) v = v.replace(/\s+#.*$/, '');
    v = v.replace(/^(["'])(.*)\1$/, '$2');
    out[kv[1]] = v === 'null' || v === '~' ? '' : v;
  }
  return out;
}

/**
 * ACs: lines that start with `AC-n` (as a list item `- **AC-n** text`, heading or bold), any indent, in file order, the
 * first per number wins. Deeper list items or indented lines under an AC are its sub-items. → [[n, text, [sub, …]], …]
 */
export function criteria(body) {
  const seen = new Set();
  const out = [];
  let cur = null;
  let indent = 0;
  for (const line of body.split(/\r?\n/)) {
    if (!line.trim()) continue;
    const at = /^\s*/.exec(line)[0].length;
    const m = /^[\s>#*-]*\**(AC-\d+)\**[\s:.)–—-]*(.*)$/.exec(line);
    if (m) {
      cur = null;
      if (!seen.has(m[1])) { seen.add(m[1]); cur = [m[1], m[2].replace(/\*+/g, '').trim(), []]; out.push(cur); indent = at; }
      continue;
    }
    if (cur && at > indent) cur[2].push(line.trim().replace(/^[-*]\s+/, '').replace(/\*+/g, ''));
    else cur = null;
  }
  return out;
}

/**
 * Per AC, the section it is under (the nearest heading above it) and its own markdown (the line after the marker and its
 * deeper lines, dedented), for the sheet and the grid's section labels. Same lines as criteria(). → {'AC-1': {sec, md}}
 */
export function acDetails(body) {
  const out = {};
  let sec = '', cur = null, indent = 0;
  for (const line of String(body).split(/\r?\n/)) {
    const h = /^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$/.exec(line);
    const at = /^\s*/.exec(line)[0].length;
    const m = /^[\s>#*-]*\**(AC-\d+)\**[\s:.)–—-]*(.*)$/.exec(line);
    if (m && !h) {
      cur = null;
      if (!out[m[1]]) { cur = out[m[1]] = { sec, md: [m[2].trim()] }; indent = at; }
      continue;
    }
    if (h) { sec = h[1].replace(/[*`_]/g, '').trim(); cur = null; continue; }
    if (!line.trim()) { if (cur) cur.md.push(''); continue; }
    if (cur && at > indent) cur.md.push(line.slice(Math.min(at, indent + 2)));
    else cur = null;
  }
  for (const k of Object.keys(out)) out[k].md = out[k].md.join('\n').trim().slice(0, 6000);
  return out;
}

const words = (text) => [...new Set(String(text ?? '').toLowerCase().split(/[^a-z0-9]+/).filter((t) => t.length > 1 && !STOP.has(t)))];
/** Whether a and b are one edit apart (a letter changed, added or dropped). */
const oneEdit = (a, b) => {
  if (Math.abs(a.length - b.length) > 1) return false;
  let i = 0;
  while (i < a.length && a[i] === b[i]) i++;
  return a.slice(i + (a.length >= b.length ? 1 : 0)) === b.slice(i + (b.length >= a.length ? 1 : 0));
};
/**
 * Same word, one a plural/short form of the other (catalogue ~ catalogues: a prefix of at least 4 letters, 2 apart at most),
 * or a typo of it in a word of 6 letters or more (challanges ~ challenges: one letter changed, added or dropped).
 */
const similar = (a, b) => a === b || (Math.min(a.length, b.length) >= 4 && Math.abs(a.length - b.length) <= 2 && (a.startsWith(b) || b.startsWith(a)))
  || (Math.min(a.length, b.length) >= 6 && oneEdit(a, b));

/**
 * How a rig's words match one text (a spec's key or title): the words they share, and whether they cover the whole text.
 * A text with a joined form ("pop-ups" → popups) is also covered by that one word. Qualifies when it covers the text or
 * shares two words, so "design" alone does not match "design-system".
 */
function hitsOn(want, text) {
  const ws = words(text);
  if (!ws.length) return { hits: [], ok: false };
  const joined = ws.length > 1 && String(text).toLowerCase().split(/[^a-z0-9-]+/).some((w) => w.includes('-')) ? ws.join('') : null;
  const hits = want.filter((t) => ws.some((x) => similar(t, x)) || (joined && similar(t, joined)));
  const covered = joined && hits.some((t) => similar(t, joined)) ? ws.length : ws.filter((x) => hits.some((t) => similar(t, x))).length;
  return { hits, ok: hits.length > 0 && (covered === ws.length || hits.length >= 2) };
}

/**
 * The one PRD a rig is about. A `feature/<key>` branch naming a PRD (or a tech spec of one) is decisive. Otherwise each PRD
 * matches when its own or a tech spec's key or title qualifies by hitsOn on the rig name and branch words; exactly one PRD
 * must. With `fuzzy` (the rig and agent screens; not the project screen's branch list), no clear name match falls back to
 * fuzzyPrd. → {prd, hits[, fuzzy]} or {prd: null, tie: [prds][, ranked]} (tie empty when nothing matched).
 */
export function matchPrd(prds, techs, { rig, branch, fuzzy = false }) {
  const feat = /^(?:feature|feat)\/(.+)$/i.exec(branch ?? '')?.[1]?.toLowerCase();
  if (feat) {
    const hit = prds.find((p) => p.fm.key?.toLowerCase() === feat || similar(p.fm.key?.toLowerCase() ?? '', feat))
      ?? prds.find((p) => techs.some((t) => t.fm.parent === p.fm.key && t.fm.key?.toLowerCase() === feat));
    if (hit) return { prd: hit, hits: [`feature/${feat}`] };
  }
  const want = [...new Set([...words(rig), ...words(branch)])];
  const best = (texts) => texts.map((t) => hitsOn(want, t)).filter((h) => h.ok).reduce((a, b) => (b.hits.length > a.length ? b.hits : a), []);
  const scored = prds.map((prd) => ({
    prd,
    hits: best([prd.fm.key, prd.fm.title, ...techs.filter((t) => t.fm.parent === prd.fm.key).flatMap((t) => [t.fm.key, t.fm.title])]),
  })).filter((s) => s.hits.length);
  if (scored.length === 1) return scored[0];
  if (!fuzzy) return { prd: null, tie: scored.map((s) => s.prd) };
  const guess = fuzzyPrd(scored.length ? scored.map((s) => s.prd) : prds, techs, want);
  return guess.prd ? { ...guess, tie: scored.map((s) => s.prd) } : { prd: null, tie: scored.map((s) => s.prd), ranked: guess.ranked };
}

/** Branch and rig words that say nothing about a feature. */
const NOISE = new Set(['fix', 'fixes', 'feature', 'feat', 'chore', 'bug', 'bugfix', 'hotfix', 'wip', 'rig', 'test', 'tests', 'testing', 'failing', 'main', 'dev', 'develop',
  'release', 'update', 'refactor', 'design', 'docs', 'doc', 'ci', 'backup', 'tmp', 'temp', 'new', 'old', 'screen', 'screens', 'components', 'component', 'worktree', 'branch']);
const tokens = (text) => String(text ?? '').toLowerCase().split(/[^a-z0-9]+/).filter((w) => w.length > 2);
/** A spec word a rig word fuzzily stands for: the same, or (5+ letters) sharing its first max(5, length - 3) letters: notif → notification, impersonate → impersonation. */
const stem = (w) => (w.length >= 5 ? w.slice(0, Math.max(5, w.length - 3)) : null);
const fuzzyHit = (w, x) => x === w || (stem(w) && x.startsWith(stem(w)));

/**
 * When names alone do not settle it: each PRD family's text (PRD and tech specs) scored on the rig's words, rarer words and
 * denser use counting more (tf-idf, per 1,000 words). A PRD is the guess when it scores 3+ and at least twice the next one.
 * → {prd, hits, fuzzy: true} or {prd: null, ranked: [prd, ...]} (best first, those with any hit).
 */
export function fuzzyPrd(prds, techs, want) {
  const ws = [...new Set(want.flatMap(tokens))].filter((w) => !NOISE.has(w) && !STOP.has(w));
  const fams = prds.map((p) => ({ prd: p, words: tokens([p.fm.key, p.fm.title, p.body, ...techs.filter((t) => t.fm.parent === p.fm.key).flatMap((t) => [t.fm.title, t.body])].join(' ')) }));
  if (!ws.length || !fams.length) return { prd: null, ranked: [] };
  const counts = fams.map((f) => Object.fromEntries(ws.map((w) => [w, f.words.filter((x) => fuzzyHit(w, x)).length])));
  const df = Object.fromEntries(ws.map((w) => [w, counts.filter((c) => c[w]).length]));
  const scored = fams.map((f, i) => {
    const hits = ws.filter((w) => counts[i][w]);
    const score = hits.reduce((a, w) => a + Math.log((fams.length + 1) / df[w]) * counts[i][w], 0) / Math.sqrt(Math.max(f.words.length, 1) / 1000);
    return { prd: f.prd, hits, score };
  }).filter((x) => x.score > 0).sort((a, b) => b.score - a.score);
  const [a, b] = scored;
  if (a && a.score >= 3 && (!b || a.score >= 2 * b.score)) return { prd: a.prd, hits: a.hits, fuzzy: true };
  return { prd: null, ranked: scored.map((x) => x.prd) };
}

/** The slug: git config, else the first backticked word after "Caliber project" in the block, else looser guesses. */
function projectSlug(top, block, specs) {
  const fromConfig = git(top, 'config', '--local', 'caliber.project');
  if (fromConfig) return fromConfig;
  const inBlock = /Caliber project\s+`([^`\s]+)`/i.exec(block ?? '')?.[1] ?? /\/projects\/([\w.-]+)/.exec(block ?? '')?.[1]
    ?? /\bproject(?:\s+slug)?\s*[:=]\s*`?([\w.-]+)`?/i.exec(block ?? '')?.[1];
  if (inBlock) return inBlock;
  for (const s of specs) {
    const slug = /\/projects\/([\w.-]+)\//.exec(s.fm.resource ?? '')?.[1];
    if (slug) return slug;
  }
  return null;
}

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const link = (href, text) => (/^https?:\/\//.test(href ?? '') ? `<a href="${esc(href)}">${esc(text)}</a>` : '');

// Colours are the app's Tokens (lib/ui/theme.dart) as light-dark(light, dark); the app sets the scheme for html tabs.
// The list is the designer's mock (.cb block). Muted is the lowest text tone: --faint is not used for text.
const CSS = `
:root{--ink:light-dark(#383A42,#DCE0E5);--ground:light-dark(#FAFAFA,#282C33);--muted:light-dark(#5C6370,#A9AFBC);
--border:light-dark(#DCDCDD,#3B414D);--divider:light-dark(#E8E8E9,#30353E);--head:light-dark(#EBEBEC,#2F343E);--fill:light-dark(#EAEAEB,#2F343E);
--accent:light-dark(#B4581E,#D9915B);--added:light-dark(#34804A,#A1C181);--removed:light-dark(#C2475A,#D07277);
--removedT:light-dark(#C2475A,#DC878C);--cell:light-dark(#FAFAFA,#1B1E23);--amber:light-dark(#946A00,#E5C07B);--blue:light-dark(#2F6DB5,#7FAEF0);
--sans:Inter,system-ui,-apple-system,"Segoe UI",sans-serif;--mono:"JetBrains Mono",ui-monospace,Menlo,Consolas,monospace}
*{box-sizing:border-box;border-radius:0}
body{margin:0;background:var(--ground);color:var(--ink);font:13px/1.4 var(--sans);-webkit-text-size-adjust:100%}
a{color:var(--accent);text-decoration:none}a:active{text-decoration:underline}
.mono{font-family:var(--mono)}
.cb{container-type:inline-size;padding:16px 0 20px}
.hd{display:flex;align-items:baseline;justify-content:space-between;gap:16px;padding:0 20px 14px}
.hd h1{font-size:15px;font-weight:600;margin:0}.hd h1 .mono{font-size:13px;font-weight:600;color:var(--muted)}
.hd nav{display:flex;gap:16px;font-size:13px}
.note{margin:0 0 12px;padding:0 20px;color:var(--muted)}
.pin{display:none;position:relative;z-index:1;height:22px;margin-right:8px;padding:0 10px;font:600 11px/1 var(--sans);letter-spacing:.2px;text-transform:uppercase;color:var(--accent);background:none;border:1px solid currentColor;cursor:pointer}
.bridge .pin{display:inline-flex;align-items:center}.pin[disabled]{opacity:.6;cursor:default}.note .pin{margin:0 0 0 6px;vertical-align:baseline}
.others{margin-top:18px}.others>summary{cursor:pointer;list-style:none}.others>summary::-webkit-details-marker{display:none}
.foot{padding:14px 20px 0;font-size:12px;color:var(--muted);margin:0}
.sl{display:flex;justify-content:space-between;align-items:center;height:32px;margin:0;padding:0 20px;background:var(--head);border-block:1px solid var(--border);
font:600 11px var(--mono);letter-spacing:.8px;text-transform:uppercase;color:var(--muted)}
.grp+.grp{margin-top:18px}
.row{border-bottom:1px solid var(--divider);background:color-mix(in srgb,var(--wash,transparent) 8%,var(--ground))}
.row.w-met{--wash:var(--added)}.row.w-violated{--wash:var(--removed)}.row.w-partial{--wash:var(--amber)}.row.w-blue{--wash:var(--blue)}
/* small text on a washed ground: one step stronger, so accent / red / green text stays at 4.5:1 or more (checked on all three washes, both themes) */
.row[class*=" w-"] :is(.meta,.work,.sub,.score,.status){--accent:light-dark(#9E4C16,#D9915B);--removedT:light-dark(#B03A4E,#E3969B);--added:light-dark(#2D7142,#A1C181);--amber:light-dark(#8A6200,#E5C07B)}
.row[class*=" w-"] .cap{--amber:light-dark(#8A6200,#E5C07B)}
.row>summary{position:relative;list-style:none}.row>summary::-webkit-details-marker{display:none}
.main{display:grid;align-items:center;column-gap:12px;min-height:44px;padding:6px 20px 6px 4px;grid-template-columns:28px minmax(0,1fr) auto;grid-template-areas:"fold title status" "fold meta prog" "fold mini mini" "fold work work"}
.fold{grid-area:fold;position:relative;z-index:1;width:28px;height:28px;display:grid;place-items:center;color:var(--muted);background:none;border:0;padding:0;cursor:pointer;font-size:10px}
button.fold::before{content:"▶"}.row[open]>summary button.fold::before{content:"▼"}
.title{grid-area:title;font-size:14px;font-weight:500;color:var(--ink);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.title a{color:var(--ink)}.title a::after{content:"";position:absolute;inset:0}
.meta{grid-area:meta;font:12px var(--mono);color:var(--muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.meta .kind{font-weight:600;letter-spacing:.8px;margin-right:6px;text-transform:uppercase}.meta .cmt{color:var(--accent)}.meta .remote{font-style:italic}
.status{grid-area:status;justify-self:end}
.prog{grid-area:prog;justify-self:end;display:flex;align-items:center;gap:8px;font:12px var(--mono);color:var(--muted)}
.work{grid-area:work;display:flex;justify-content:space-between;gap:12px;font:12px var(--mono);color:var(--muted);margin-top:2px}
.work:empty{display:none}.work a{position:relative;z-index:1}
.score{display:none}
.bar{display:flex;gap:2px}.bar i{width:16px;height:4px;background:var(--border)}.bar i.on{background:var(--added)}
.pill{display:inline-flex;align-items:center;height:22px;padding:0 8px;font:600 11px/1 var(--sans);letter-spacing:.2px;white-space:nowrap;text-transform:uppercase}
.p-done{color:var(--added);box-shadow:inset 0 0 0 1px var(--added)}.p-out{color:var(--ink);box-shadow:inset 0 0 0 1px var(--ink)}.p-light{color:var(--ink);background:var(--fill)}
.rig::before{content:"";display:inline-block;width:7px;height:7px;background:var(--added);margin-right:6px}.rig.off::before{background:var(--border)}
.pr{color:var(--accent);margin-left:auto}
@container (min-width:820px){
.main{grid-template-columns:28px minmax(0,1fr) 96px 124px 168px 196px;grid-template-areas:"fold title status prog score work" "fold meta status prog score work" "fold mini status prog score work"}
.status,.prog,.score,.work{align-self:center;grid-row:1 / span 3;margin:0}
.status,.prog{justify-self:start}
.score{display:block;font:12px var(--mono);color:var(--muted)}.score b{color:var(--removedT);font-weight:500}
.work{justify-content:flex-end;text-align:right}.meta .st{display:none}
.cols{display:grid;grid-template-columns:28px minmax(0,1fr) 96px 124px 168px 196px;column-gap:12px;padding:0 20px 0 4px;height:26px;align-items:center;
font:600 11px var(--mono);letter-spacing:.8px;color:var(--muted);text-transform:uppercase;border-bottom:1px solid var(--divider)}
.cols span:first-child{grid-column:2}.cols span:last-child{text-align:right}}
@container (max-width:819px){.cols{display:none}}
.more{padding:0 20px 8px 32px;display:grid;grid-template-columns:minmax(0,1fr)}.crit{min-width:0}
.sub{display:flex;justify-content:space-between;align-items:center;gap:12px;min-height:34px;border-top:1px solid var(--divider);font-size:13px}
.sub:first-child{border-top:0}
.sub .k{font:600 11px var(--mono);letter-spacing:.8px;color:var(--muted);text-transform:uppercase;flex:none;width:64px}
.sub .v{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.sub .v.wrap{white-space:normal;font:12px var(--mono);color:var(--muted);padding:6px 0}
.sub .v a{color:var(--ink)}
.sub .r{flex:none;display:flex;gap:12px;align-items:center;font:12px var(--mono);color:var(--muted)}.sub .r a{color:var(--accent)}
.bad{color:var(--removedT);font-weight:500}.amb{color:var(--amber);font-weight:500}.n{white-space:nowrap}
.crit{border-top:1px solid var(--divider)}
.crit>summary{display:flex;justify-content:space-between;align-items:center;height:34px;cursor:pointer;list-style:none;font:600 11px var(--mono);letter-spacing:.8px;color:var(--muted);text-transform:uppercase}
.crit>summary::-webkit-details-marker{display:none}.crit>summary::after{content:"▶";font-size:10px}.crit[open]>summary::after{content:"▼"}
.cap{font-size:12px;color:var(--muted);padding:2px 0}.cap.warn{color:var(--amber)}
.grid{display:flex;flex-wrap:wrap;gap:4px;padding:6px 0 8px}
.gsec{flex-basis:100%;font:600 10px var(--mono);letter-spacing:.6px;text-transform:uppercase;color:var(--muted);padding:6px 0 0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.gsec:first-child{padding-top:0}
/* the collapsed row's mini grid: one square per AC, the tile's colours */
.mini{grid-area:mini;display:flex;flex-wrap:wrap;gap:2px;padding:4px 0 2px;max-width:460px}
.mini i{width:6px;height:6px;background:var(--border)}
.mini i.m{background:var(--added)}.mini i.v{background:var(--removed)}.mini i.e{background:var(--blue)}
.mini i.x,.mini i.p{background:none;box-shadow:inset 0 0 0 1.5px var(--removed)}.mini i.u{background:var(--amber)}
.row[open] .mini{display:none}
#sheet .sec{font:600 10px var(--mono);letter-spacing:.6px;text-transform:uppercase;color:var(--muted);margin:2px 0 6px}
#sheet .acmd p{margin:0 0 6px}#sheet .acmd ul,#sheet .acmd ol{margin:0 0 8px;padding-left:18px}#sheet .acmd code{font:12px var(--mono);background:var(--fill);padding:0 3px}
.tile{position:relative;min-width:40px;height:36px;padding:0 6px;border:0;background:var(--fill);box-shadow:inset 0 0 0 1px var(--border);color:var(--muted);font:500 12px var(--mono);cursor:pointer}
.tile.met{background:var(--added);box-shadow:none;color:var(--cell)}.tile.violated{background:var(--removed);box-shadow:none;color:var(--cell)}
.tile.missing{background:none;box-shadow:inset 0 0 0 2px var(--removed);color:var(--ink)}
.tile.probable{background:none;box-shadow:none;border:2px dashed var(--removed);color:var(--ink)}
.tile.unclear{background:repeating-linear-gradient(135deg,color-mix(in srgb,var(--amber) 55%,transparent) 0 2px,transparent 2px 5px),var(--fill);box-shadow:inset 0 0 0 2px var(--amber);color:var(--ink)}
.tile.elsewhere{background:var(--blue);box-shadow:none;color:var(--cell)}
.cm{position:absolute;top:0;right:0;min-width:10px;height:10px;padding:0 2px;background:var(--accent);color:var(--cell);font:700 8px/10px var(--mono);font-style:normal}
.cm.old{background:var(--muted)}
.legend{font-size:12px;color:var(--muted);padding-bottom:6px}
#bd{position:fixed;inset:0;background:rgba(0,0,0,.5);display:none}#bd.on{display:block}
#sheet{position:fixed;left:0;right:0;bottom:0;max-height:70vh;overflow:auto;padding:20px;background:var(--ground);border-top:1px solid var(--border);display:none}#sheet.on{display:block}
#sheet h3{margin:0;font:600 14px var(--mono)}#sheet .st{margin:4px 0 10px;font-size:12px;color:var(--muted)}#sheet p{margin:0 0 8px;white-space:pre-wrap}
#sheet ul{margin:0 0 8px;padding-left:18px;color:var(--muted)}#sheet .f{color:var(--amber);font-size:12px;margin:0 0 4px}
#sheet .th{border-left:2px solid var(--border);padding-left:10px;margin:8px 0}#sheet .au{font:600 11px var(--mono);color:var(--muted)}
#sheet button{margin-top:8px;padding:8px 16px;border:1px solid var(--border);background:var(--fill);color:var(--ink);font:600 12px var(--mono);cursor:pointer}
`;

const page = (body) => `<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Caliber</title><style>${CSS}${VIEW_CSS}${DOC_CSS}</style></head>
<body>${body}</body></html>
`;

/** The mini strip's class per verdict, one letter each (met, violated, elsewhere, missing, probable, unclear). */
const MINI = { met: 'm', violated: 'v', elsewhere: 'e', missing: 'x', probable: 'p', unclear: 'u' };
const STATE = { met: 'Met', violated: 'Violated', missing: 'Missing (not built)', unclear: 'Unclear', elsewhere: 'In another PR', probable: 'Probably violated (from findings)', none: 'Unknown' };
const COLOUR = { met: 'green = met', violated: 'red = violated', missing: 'grey with red outline = missing', unclear: 'amber hatch = unclear', elsewhere: 'blue = in another PR', probable: 'red dashed outline = probably violated', none: 'plain = unknown' };
const plural = (n, w) => `${n} ${w}${n === 1 ? '' : 's'}`;

// ---- work: branches, worktrees and the rigs running in them --------------------------------------------------------

/** `git worktree list --porcelain` → [{path, branch}] (branch short name, null when detached). */
export function parseWorktrees(text) {
  return String(text).split(/\n\n+/).flatMap((blk) => {
    const path = /^worktree (.+)$/m.exec(blk)?.[1];
    return path ? [{ path, branch: /^branch refs\/heads\/(.+)$/m.exec(blk)?.[1] ?? null }] : [];
  });
}

/** `for-each-ref` lines "name<TAB>unix time<TAB>sha" → [{name, ts, sha}]. */
export function parseRefs(text) {
  return String(text).split('\n').flatMap((l) => {
    const [name, ts, sha] = l.split('\t');
    return name && sha ? [{ name, ts: Number(ts) || 0, sha }] : [];
  });
}

/** The host's local branches, worktrees and (if the `rig` CLI answers within 5 s) every rig node with its cwd. Reads only. */
export function gather(top) {
  const worktrees = parseWorktrees(git(top, 'worktree', 'list', '--porcelain'));
  const refs = parseRefs(git(top, 'for-each-ref', 'refs/heads', '--format=%(refname:short)\t%(committerdate:unix)\t%(objectname)'));
  let nodes = null;
  try {
    const r = spawnSync('rig', ['ps', '--nodes', '-A', '--full', '--json'], { encoding: 'utf8', timeout: 5000, maxBuffer: 32 << 20 });
    if (r.status === 0) nodes = JSON.parse(r.stdout);
  } catch { /* no rig CLI: skip */ }
  return { worktrees, refs, nodes: Array.isArray(nodes) ? nodes : null };
}

/**
 * gather() without blocking: `rig ps` (up to 5 s) runs while the Caliber calls are in flight, so the two overlap inside the
 * page's 10 s. Same result shape.
 */
export async function gatherAsync(top) {
  const worktrees = parseWorktrees(git(top, 'worktree', 'list', '--porcelain'));
  const refs = parseRefs(git(top, 'for-each-ref', 'refs/heads', '--format=%(refname:short)\t%(committerdate:unix)\t%(objectname)'));
  const nodes = await new Promise((done) => {
    try {
      execFile('rig', ['ps', '--nodes', '-A', '--full', '--json'], { encoding: 'utf8', timeout: 5000, maxBuffer: 32 << 20 }, (err, stdout) => {
        try { done(err ? null : JSON.parse(stdout)); } catch { done(null); }
      });
    } catch { done(null); } // no rig CLI: skip
  });
  return { worktrees, refs, nodes: Array.isArray(nodes) ? nodes : null };
}

/**
 * Per PRD key, the local branches that match it (the rig screen's rules, on the branch name), newest first, each with its
 * worktree folder and the rigs running there: a seat belongs to the deepest worktree its cwd is in.
 * → {prdKey: [{name, path, ts, sha, rigs: [{rig, agents, running}]}]}
 */
export function workOf({ worktrees, refs, nodes }, prds, techs) {
  const paths = worktrees.map((w) => w.path);
  const at = new Map();
  for (const n of nodes ?? []) {
    if (typeof n.cwd !== 'string' || (n.nodeKind && n.nodeKind !== 'agent')) continue;
    const p = paths.filter((x) => n.cwd === x || n.cwd.startsWith(`${x}/`)).sort((a, b) => b.length - a.length)[0];
    if (!p) continue;
    const rigs = at.get(p) ?? new Map();
    const r = rigs.get(n.rigName) ?? { rig: n.rigName, agents: 0, running: 0 };
    r.agents++;
    if (n.sessionStatus === 'running') r.running++;
    rigs.set(n.rigName, r);
    at.set(p, rigs);
  }
  const out = {};
  for (const ref of [...refs].sort((a, b) => b.ts - a.ts)) {
    const prd = matchPrd(prds, techs, { rig: '', branch: ref.name }).prd;
    if (!prd) continue;
    const path = worktrees.find((w) => w.branch === ref.name)?.path ?? null;
    (out[prd.fm.key] ??= []).push({ ...ref, path, rigs: [...(at.get(path)?.values() ?? [])] });
  }
  return out;
}

export function ago(ts, now = Date.now() / 1000) {
  const d = Math.max(0, now - ts);
  return d < 3600 ? `${Math.floor(d / 60)}m ago` : d < 86400 ? `${Math.floor(d / 3600)}h ago` : `${Math.floor(d / 86400)}d ago`;
}

/** A PR's GitHub address from get_check_status's change.repo and number; null unless repo is owner/name. */
export const prUrl = (repo, n) => (/^[\w.-]+\/[\w.-]+$/.test(repo ?? '') && Number.isInteger(n) ? `https://github.com/${repo}/pull/${n}` : null);

/** Board order: a running rig on the spec's branch first (2), then an open PR (1). */
export const rank = (key, work, status) => (work?.[key] ?? []).reduce((r, b) => Math.max(r, (b.rigs.some((x) => x.running) ? 2 : 0) + (status?.branches?.[b.name]?.state === 'open' && status.branches[b.name].pr ? 1 : 0)), 0);

/** A rig and a PR for the row's right edge: the running rig first, the open PR first. */
function rowWork(work, status) {
  const list = work ?? [];
  const rig = list.flatMap((b) => b.rigs).sort((a, b) => b.running - a.running)[0];
  const pr = list.map((b) => status?.branches?.[b.name]).filter((x) => prUrl(x?.repo, x?.pr)).sort((a, b) => (b.state === 'open') - (a.state === 'open'))[0];
  const html = `${rig ? `<span class="rig${rig.running ? '' : ' off'}">${esc(rig.rig)}</span>` : ''}${pr ? link(prUrl(pr.repo, pr.pr), `PR #${pr.pr}`).replace('<a ', '<a class="pr" ') : ''}`;
  return `<span class="work">${html}</span>`;
}

/** WORK and CHECK rows of one PRD (project screen): per branch the rigs, age and PR; the Caliber link goes with the check. */
function workRows(work, status, slug, now) {
  if (!work?.length) return '';
  const assure = (pr, name) => (slug ? link(`${PORTAL}/projects/${slug}/assure/${pr?.pr ? `pr/${pr.pr}` : `branch/${encodeURI(name)}`}`, 'Caliber') : '');
  const rows = work.map((b, i) => {
    const pr = status?.branches?.[b.name];
    const url = prUrl(pr?.repo, pr?.pr);
    return `<div class="sub"><span class="k">${i ? '' : 'Work'}</span><span class="v mono" title="${esc(b.path ? basename(b.path) : '')}">${esc(b.name)}</span><span class="r"><span>${esc(ago(b.ts, now))}</span>${url ? link(url, `PR #${pr.pr}`) : assure(pr, b.name)}</span></div>`;
  });
  const checks = work.filter((b) => status?.branches?.[b.name]?.label).map((b, i) => {
    const pr = status.branches[b.name];
    return `<div class="sub"><span class="k">${i ? '' : 'Check'}</span><span class="v">${work.length > 1 ? `${esc(b.name)}: ` : ''}${esc(pr.label)}</span><span class="r">${pr.pr ? assure(pr, b.name) : ''}</span></div>`;
  });
  return rows.join('') + checks.join('');
}

/** The AC sheet: a JSON blob of escaped-by-construction data (< > & written as \u escapes) and the script that shows it with textContent only. */
export function sheet(data, always = false) {
  if (!Object.keys(data).length && !always) return '';
  const json = JSON.stringify(data).replace(/[<>&\u2028\u2029]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
  return `<div id="bd"></div><div id="sheet" role="dialog" aria-modal="true"></div>
<script type="application/json" id="acd">${json}</script>
<script>
(function(){var D=JSON.parse(document.getElementById('acd').textContent),bd=document.getElementById('bd'),sh=document.getElementById('sheet');
function el(t,c,x){var e=document.createElement(t);if(c)e.className=c;if(x!=null)e.textContent=x;return e}
function close(){bd.className='';sh.className='';sh.textContent=''}
var TS={met:'Met',violated:'Violated',missing:'Missing (not built)',unclear:'Unclear',elsewhere:'In another PR',probable:'Probably violated (from findings)'};
function show(id){var t=document.querySelector('.tile[data-id="'+id.split('"').join('')+'"]'),d=D[id]||{n:id.split('|')[1],state:t&&t.title?(t.title.split(' · ')[1]||''):(TS[t?t.className.split(' ')[1]:'']||'Not checked'),findings:[],subs:[],note:'',comments:0,link:''};
d.subs=d.subs||[];d.findings=d.findings||[];sh.textContent='';sh.appendChild(el('h3','',d.n));sh.appendChild(el('div','st',d.state));
if(d.sec)sh.appendChild(el('div','sec',d.sec));
var md=d.md&&window.mdParse&&window.mdDom?window.mdDom(window.mdParse(d.md)):null;
if(md){var box=el('div','acmd');box.appendChild(md);sh.appendChild(box);d.subs=[]}
else if(d.text==null&&window.caliberAcText){var ph=el('p','st','Loading the criterion…');sh.appendChild(ph);window.caliberAcText(id.split('|')[0],d.n).then(function(a){if(!a){ph.textContent='Not found in the latest text: Open in PRD.';return}var b=el('div','acmd');if(a.sec)b.appendChild(el('div','sec',a.sec));b.appendChild(window.mdDom(window.mdParse(a.md)));ph.replaceWith(b)},function(e){ph.textContent=String(e)})}
else sh.appendChild(el('p',d.text==null?'st':'',d.text==null?'Too many criteria to list here: Open in PRD reads it with its comments.':d.text));
if(d.subs.length){var u=el('ul');d.subs.forEach(function(s){u.appendChild(el('li','',s))});sh.appendChild(u)}
if(d.note)sh.appendChild(el('p','',d.note));
d.findings.forEach(function(f){sh.appendChild(el('div','f','Open finding: '+f))});
if(d.comments){var c=el('div','f',d.comments+' open comment'+(d.comments>1?'s':''));if(/^https?:\\/\\//.test(d.link)){var a=el('a','',' Open in Caliber');a.href=d.link;c.appendChild(a)}sh.appendChild(c)}
if(d.discussion){d.discussion.open.forEach(function(t){var b=el('div','th');if(t.outdated)b.appendChild(el('div','au','(outdated)'));t.comments.forEach(function(m){b.appendChild(el('div','au',m.author+(m.at?' · '+m.at:'')));b.appendChild(el('p','',m.body));if(m.more&&/^https?:\\/\\//.test(d.link)){var l=el('a','','more in Caliber');l.href=d.link;b.appendChild(l)}});sh.appendChild(b)});if(d.discussion.resolved)sh.appendChild(el('div','st','+'+d.discussion.resolved+' resolved'))}
var o=el('button','open-doc','Open in PRD');o.type='button';o.setAttribute('data-key',id.split('|')[0]);o.setAttribute('data-ac',d.n);sh.appendChild(o);
var b=el('button','','Close');b.type='button';b.onclick=close;sh.appendChild(b);bd.className='on';sh.className='on'}
document.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('.tile');if(t)show(t.getAttribute('data-id'));else if(e.target===bd)close()});
document.addEventListener('keydown',function(e){if(e.key==='Escape')close()})})();
</script>`;
}

/** One line saying where the tile colours come from and whether to trust them, per conformance.state. */
function sourceLine(c, movedOn) {
  const sha = c.head_sha.slice(0, 7) || 'an unknown commit';
  const base = `Caliber check at ${sha}`;
  const line = { done: `${base}, done`, low: `${base}, below the minimum ${c.min}`, stale: `${base}, stale (from ${sha})`, waived: `Waived${c.usable ? `, old verdicts from ${sha}` : ''}`,
    not_required: `${base}, not required for merge`, missing: 'Not checked against the spec', other_repository: 'Checked in another repository',
    not_applicable: 'No spec to check, nothing per AC', not_linked: 'No spec linked' }[c.state] ?? (c.usable ? base : 'No check verdicts');
  return line + (movedOn && c.state !== 'stale' ? `, from ${sha}, branch moved on` : '');
}
/** Above the grid: the source/state line (warned when it needs care), count mismatch, out of scope. */
function verdictBlock(c, movedOn, mismatch) {
  const warn = movedOn || ['low', 'stale', 'waived', 'missing', 'other_repository', 'not_linked'].includes(c.state);
  return `<div class="cap${warn ? ' warn' : ''}">${esc(sourceLine(c, movedOn))}</div>`
    + (mismatch ? '<div class="cap warn">AC list differs from the checked one</div>' : '')
    + (c.outOfScope.length ? `<div class="cap">Out of scope (${c.outOfScope.length}): ${esc(c.outOfScope.join('; '))}</div>` : '');
}

/**
 * The conformance data for a PRD and the head it should be compared with: every check that counts toward it. On the rig and
 * agent screens (`expanded`) the branch's own check goes first; then, on every screen, the PRD's deliverable PRs (merged ones
 * too) and on the project screen its local branches not already among them; checks with verdicts first, then open, then newest.
 * A check counts when it was made against the PRD or one of its tech specs and plans (`family`): Caliber checks a tech spec's
 * PR against the PRD's criteria (conformance.spec_key is the tech spec's key).
 * → { c: the first with verdicts (source line, score, wash), sha, list: all of them } or null.
 */
function conformanceFor(prd, status, work, expanded, family = []) {
  const keys = new Set([prd.fm.key, ...family]);
  const mine = (c) => c && (keys.has(c.spec_key) || keys.has(c.set_key));
  const ok = (c) => c && (mine(c) || (!c.spec_key && !c.usable)); // a state with no spec (not_linked, not_applicable) belongs to the one PRD on the rig/agent screen
  const rc = expanded ? status?.check : null;
  const own = ok(rc?.conformance) ? [{ c: rc.conformance, sha: rc.sha, own: true }] : [];
  const del = status?.deliverables?.[prd.fm.key];
  const prs = new Set((del?.prs ?? []).map((p) => `${p.repo}#${p.pr}`));
  const hits = [
    ...(del?.prs ?? []).filter((p) => mine(p.conformance) && !(rc?.pr && p.pr === rc.pr && p.repo === rc.repo))
      .map((p) => ({ c: p.conformance, sha: p.conformance.head_sha, open: p.state === 'open', at: p.at })),
    ...(expanded ? [] : (work ?? []).map((b) => ({ b, r: status?.branches?.[b.name] })).filter((x) => mine(x.r?.conformance) && !prs.has(`${x.r.repo}#${x.r.pr}`))
      .map((x) => ({ c: x.r.conformance, sha: x.b.sha, open: x.r.state === 'open' || !x.r.pr, at: new Date((x.b.ts ?? 0) * 1000).toISOString() }))),
  ];
  // checks with verdicts first (a later check with none, e.g. a spec-sync PR, must not hide an earlier one), then open, then newest
  hits.sort((a, b) => (b.c.usable - a.c.usable) || (b.open - a.open) || String(b.at).localeCompare(String(a.at)));
  const all = [...own, ...hits];
  if (!all.length) return null;
  const first = all.find((h) => h.c.usable) ?? all[0];
  return { c: first.c, sha: first.sha, list: all.map((h) => h.c) };
}
const checkedCount = (c) => Object.values(c.verdicts).reduce((a, b) => a + b, 0);
/**
 * One AC's verdict across the checks (first first): an AC a check lists as unmet or elsewhere has that verdict; an AC it does
 * not list is met only when the check judged every AC (Caliber names only the unmet ones), else that check says nothing on it.
 * The first check with a verdict other than elsewhere wins; elsewhere only when no check has one; 'unchecked' when none does.
 */
export function acVerdict(n, list, acCount) {
  let elsewhere = false;
  for (const c of list) {
    if (!c?.usable) continue;
    const u = c.unmet.find((x) => x.id === n);
    if (u) return { v: u.status, c, note: u.note };
    const e = c.elsewhere.find((x) => x.id === n);
    if (e) { elsewhere ||= { v: 'elsewhere', c, note: e.note }; continue; }
    if (checkedCount(c) >= acCount) return { v: 'met', c, note: '' };
  }
  return elsewhere || { v: 'unchecked', c: null, note: '' };
}
const sameCommit = (a, b) => !a || !b || a.startsWith(b) || b.startsWith(a);

/** A spec's title: its Caliber link, which the page's viewer takes over (data-key) when the app gives it the bridge. */
const titleLink = (url, title, key, cls) => {
  const attrs = `${cls ? ` class="${cls}"` : ''}${key ? ` data-key="${esc(key)}"` : ''}`;
  return /^https?:\/\//.test(url ?? '') ? `<a${attrs} href="${esc(url)}">${esc(title)}</a>` : key ? `<a${attrs}>${esc(title)}</a>` : esc(title);
};
const pill = (status) => { const s = status || 'draft'; return `<span class="pill ${s === 'approved' ? 'p-done' : s === 'in_review' ? 'p-out' : 'p-light'}">${esc(s.replace(/_/g, ' '))}</span>`; };
const nz = (n, w, cls = '') => (n ? `<span class="n${cls ? ` ${cls}` : ''}">${n} ${w}</span>` : '');
/** Non-zero counts only, each item on one line; "reported" is the default and left out, "independent" is said. */
const verdictCountsRow = (c) => [nz(c.verdicts.met, 'met'), nz(c.verdicts.violated, 'violated', 'bad'), nz(c.verdicts.missing, 'missing'), nz(c.verdicts.unclear, 'unclear'), nz(c.verdicts.elsewhere, 'elsewhere'),
  c.score != null && `<span class="n">score ${c.score}</span>`, c.independence && c.independence !== 'reported' && '<span class="n">independent</span>'].filter(Boolean).join(' · ');
/** The check's state in words, for the score cell and the phone's meta line: red when any AC is violated, amber when any is missing or unclear. */
const stateText = (c) => (!c ? null : c.verdicts.violated ? { cls: 'bad', text: `${c.verdicts.violated} violated` } : c.verdicts.missing + c.verdicts.unclear ? { cls: 'amb', text: [c.verdicts.missing && `${c.verdicts.missing} missing`, c.verdicts.unclear && `${c.verdicts.unclear} unclear`].filter(Boolean).join(' · ') } : null);
/** The row's wash, like a terminal's: red when any AC is violated, amber when any is missing or unclear, green when all are met; none when unchecked. */
/** Without a check: the spec's delivery, in_progress amber, implemented and deployed blue, verified green, not started plain. */
const deliveryWash = (d) => ({ in_progress: ' w-partial', implemented: ' w-blue', deployed: ' w-blue', verified: ' w-met' })[d] ?? '';
const washOf = (c, complete = true) => (!c ? '' : c.verdicts.violated > 0 ? ' w-violated' : c.verdicts.missing + c.verdicts.unclear > 0 ? ' w-partial' : complete ? ' w-met' : '');

/**
 * One row per spec (the designer's list): fold, title, key/version/comments, status, delivery, score, rig and PR; unfolded, the TECH,
 * WORK and CHECK rows and the AC grid (verdict = tile colour, comments = corner, spec level = this row). `flat` has no unfolded part.
 */
function rowOf(item, techs, status, data, { expanded = false, flat = false, work = null, slug = null, now, branch = '', plans = [], compact = false, grids = true, minis = true, pin = '' } = {}) {
  const { fm, body } = item;
  const isPrd = fm.kind === 'prd';
  const st = status?.specs?.[fm.key] ?? {};
  const check = expanded ? status?.check : null;
  const acs = isPrd ? criteria(body) : [];
  const flagged = check?.acs ?? {};
  const version = st.version ?? fm.version;
  const vtxt = Number.isInteger(st.version) && Number.isInteger(st.approved_version) && st.version > st.approved_version ? `v${st.version}, approved v${st.approved_version}` : version ? `v${version}` : '';
  const url = st.url ?? fm.resource;
  const idx = STEPS.indexOf(st.delivery);
  const named = acs.map((a) => a[0]).filter((n) => flagged[n]);
  // verdict: Caliber's per-AC check when its state allows, else open conformance findings naming the AC ("probably"), else unknown
  const conf = isPrd ? conformanceFor(item, status, work, expanded, [...techs, ...plans].map((t) => t.fm.key)) : null;
  const usable = !!conf?.c.usable;
  const noPerAc = !!conf && ['other_repository', 'not_applicable'].includes(conf.c.state);
  const movedOn = usable && !sameCommit(conf.sha, conf.c.head_sha);
  const total = usable ? checkedCount(conf.c) : 0;
  const coverage = isPrd ? status?.deliverables?.[fm.key]?.criteria ?? null : null;
  const verdicts = usable ? Object.fromEntries(acs.map(([n]) => [n, acVerdict(n, conf.list, acs.length)])) : {};
  const verdictOf = (n) => (usable ? (verdicts[n].v === 'unchecked' && flagged[n] ? 'probable' : verdicts[n].v === 'unchecked' ? 'none' : verdicts[n].v) : !noPerAc && flagged[n] ? 'probable' : 'none');
  // every AC judged by some check: unlisted ones are known met; otherwise the row is not called all met
  const complete = usable && acs.every(([n]) => verdicts[n].v !== 'unchecked');
  // the row's counts over every check that counts toward the PRD, per AC (the newest check alone misses merged work)
  const agg = { met: 0, violated: 0, missing: 0, unclear: 0, elsewhere: 0 };
  if (usable) for (const [n] of acs) if (verdicts[n].v in agg) agg[verdicts[n].v]++;
  const rowC = usable ? { ...conf.c, verdicts: conf.list.length > 1 ? agg : conf.c.verdicts, score: conf.list.length > 1 ? null : conf.c.score } : null;
  const present = new Set();
  const det = isPrd ? acDetails(body) : {};
  let lastSec = null;
  const mini = [];
  const tiles = acs.map(([n, text, subs]) => {
    const id = `${fm.key}|${n}`;
    const v = verdictOf(n);
    present.add(v);
    const c = status?.threads?.[fm.key]?.[n] ?? 0;
    const disc = status?.discussion?.[fm.key]?.[n] ?? null;
    const old = !!disc?.open.length && disc.open.every((t) => t.outdated);
    const stateText = `${usable && v === 'none' ? 'Not checked' : STATE[v]}${usable && movedOn && verdicts[n]?.c === conf.c ? `, from ${conf.c.head_sha.slice(0, 7)}` : ''}`;
    const extra = { findings: flagged[n] ?? [], note: verdicts[n]?.note ?? '', comments: c, link: /^https?:\/\//.test(url ?? '') ? url : '' };
    // compact (a project too big for one page): no AC text here, the PRD viewer has it; sheet data only where there is more than the state
    if (!compact) data[id] = { n, state: stateText, text, subs, md: det[n]?.md ?? '', sec: det[n]?.sec ?? '', ...extra, discussion: disc };
    // a compact page keeps a check's note short (the PRD viewer and Caliber have it whole) so the grids still fit the page
    // (and leaves out empty fields and the link, which the sheet uses only beside comments)
    else if (extra.note || extra.findings.length || c) {
      data[id] = { n, state: stateText };
      if (extra.note) data[id].note = extra.note.length > 90 ? `${extra.note.slice(0, 89)}…` : extra.note;
      if (extra.findings.length) data[id].findings = extra.findings;
      if (c) Object.assign(data[id], { comments: c, link: extra.link });
    }
    const tip = `${n} · ${stateText}${c ? ` · ${plural(c, 'open comment')}${old ? ' (outdated)' : ''}` : ''}${compact ? '' : ` · ${text.length > 120 ? `${text.slice(0, 120)}…` : text}`}`;
    mini.push(v === 'none' ? '<i></i>' : `<i class=${MINI[v]}></i>`); // one letter: 1,200 squares on a big project
    const sec = det[n]?.sec ?? '';
    const label = sec !== lastSec && sec ? `<span class="gsec">${esc(sec)}</span>` : '';
    lastSec = sec;
    // compact: a tile with no sheet data carries no title or type (1,200 tiles); the sheet and the reading view read its state
    // from its colour class (and 'from <sha>' only matters where there is a note, which has sheet data)
    const bare = compact && !data[id];
    return `${label}<button${compact ? '' : ' type="button"'} class="tile ${v}" data-id="${esc(id)}"${bare ? '' : ` title="${esc(tip)}"`}>${esc(n.slice(3))}${c ? `<i class="cm${old ? ' old' : ''}">${c > 1 ? c : ''}</i>` : ''}</button>`;
  }).join('');
  const source = usable ? sourceLine(conf.c, movedOn) : conf && noPerAc ? sourceLine(conf.c, false) : named.length ? 'Worked out from findings' : 'No per-AC check data';
  const legend = `${usable || noPerAc ? '' : `${esc(source)}. `}${[...Object.keys(COLOUR)].filter((k) => present.has(k)).map((k) => (k === 'none' && usable ? 'plain = not checked' : COLOUR[k])).join('; ')}.${Object.keys(status?.threads?.[fm.key] ?? {}).length ? ' Corner = open comments (grey: outdated).' : ''}`;

  // unfolded: one left edge, hairlines only
  const famRow = (t, label) => {
    const s = status?.specs?.[t.fm.key] ?? {};
    return `<div class="sub"><span class="k">${label}</span><span class="v">${titleLink(s.url ?? t.fm.resource, t.fm.title || t.fm.key, t.fm.key, '')}</span><span class="r">${Number.isFinite(s.open_threads) && s.open_threads ? `<span class="cmt">${plural(s.open_threads, 'comment')}</span>` : ''}${pill(s.status ?? t.fm.status)}</span></div>`;
  };
  const techRows = techs.map((t, i) => famRow(t, i ? '' : 'Tech')).join('') + plans.map((t, i) => famRow(t, i ? '' : 'Plan')).join('');
  const prLink = prUrl(check?.repo, check?.pr) ? link(prUrl(check.repo, check.pr), `PR #${check.pr}`) : '';
  const checkText = [check?.label && esc(check.label), Number.isFinite(check?.open) && !String(check?.label ?? '').includes(String(check.open)) && plural(check.open, 'open finding')].filter(Boolean).join(' · ');
  const checkRows = expanded
    ? (prLink ? `<div class="sub"><span class="k">Work</span><span class="v mono">${esc(branch)}</span><span class="r">${prLink}</span></div>` : '') + (checkText ? `<div class="sub"><span class="k">Check</span><span class="v">${checkText}</span></div>` : '')
    : workRows(work, status, slug, now);
  const covText = coverage?.of ? `${coverage.met} of ${coverage.of} met${coverage.not_met ? ` · <span class="n bad">${coverage.not_met} not met</span>` : ''}${coverage.unclaimed ? ` · ${coverage.unclaimed} unclaimed` : ''}` : '';
  const countsText = [covText && `<span class="n">Caliber: ${covText}</span>`, usable && verdictCountsRow(rowC), usable && conf.list.length > 1 && `<span class="n">over ${conf.list.length} checks</span>`].filter(Boolean).join(' · ');
  const counts = countsText ? `<div class="sub"><span class="k">${checkRows.includes('>Check<') ? '' : 'Check'}</span><span class="v wrap">${countsText}</span></div>` : '';
  const unchecked = usable ? acs.filter(([n]) => verdicts[n].v === 'unchecked').length : 0;
  const partial = unchecked ? `<div class="cap">${unchecked} of ${acs.length} not checked${conf.list.length === 1 && conf.c.verdicts.met ? ` (Caliber counts ${conf.c.verdicts.met} met but does not name them)` : ''}</div>` : '';
  // Caliber's coverage gives totals only, never which ACs: when its met count differs from the tiles', say so instead of hiding it
  const tileMet = usable ? acs.filter(([n]) => verdicts[n].v === 'met').length : 0;
  const differs = usable && coverage?.of && coverage.of === acs.length && tileMet !== coverage.met
    ? `<div class="cap">The checks here mark ${tileMet} met; Caliber counts ${coverage.met} (it does not say which ACs, so the tiles show each check's verdicts)</div>` : '';
  const crit = acs.length && grids ? `<details class="crit"${expanded ? ' open' : ''}><summary>Acceptance criteria (${acs.length})</summary>${conf ? verdictBlock(conf.c, movedOn, usable && total > acs.length) + partial + differs : ''}${named.length ? `<div class="cap warn">ACs with open findings: ${esc(named.join(', '))}</div>` : ''}<div class="grid">${tiles}</div><div class="legend">${legend}</div></details>` : '';
  const more = flat ? '' : techRows + checkRows + counts + crit;

  const s = st.status ?? fm.status;
  const d = idx > 0 ? idx + 1 : 0;
  const prog = idx >= 0 ? `<span class="prog" title="Delivery (whole spec): ${esc(st.delivery.replace(/_/g, ' '))}"><span class="bar">${STEPS.map((_, i) => `<i${i < d ? ' class="on"' : ''}></i>`).join('')}</span>${d}/${STEPS.length}</span>` : '<span class="prog"></span>';
  const c = rowC;
  const cov = coverage?.of ? `${coverage.met} of ${coverage.of} met` : '';
  // Caliber's coverage, when it has some, is the row's state (its numbers, as its deliverable page shows them); tiles keep each check's detail
  // except where coverage has counted nothing yet (a branch Caliber has not linked: 0 of N) and on a rig whose own branch check
  // has verdicts: that check is the newest word on the work there, and the tiles show it first
  const ownFirst = expanded && usable && conf.c === status?.check?.conformance;
  const byCov = !!cov && coverage.met + coverage.not_met > 0 && !ownFirst;
  const ss = byCov ? (coverage.not_met ? { cls: 'bad', text: `${coverage.not_met} not met · ${cov}` } : coverage.met < coverage.of ? { cls: '', text: cov } : null)
    : stateText(c) ?? (c && !complete ? { cls: '', text: `${c.verdicts.met} of ${acs.length} met` } : null);
  const wash = byCov ? (coverage.not_met ? ' w-violated' : coverage.met >= coverage.of ? ' w-met' : ' w-partial') : washOf(c, complete);
  const score = `<span class="score">${ss ? `${ss.cls === 'bad' && !byCov && c?.score != null ? `${c.score} · ` : ''}<span class="${ss.cls}">${ss.text}</span>` : c?.score ?? ''}</span>`;
  const title = fm.title || fm.key;
  const comments = Number.isFinite(st.open_threads) && st.open_threads > 0 ? ` · <span class="cmt">${plural(st.open_threads, 'comment')}</span>` : '';
  const remote = item.remote ? ' · <span class="remote">not in the repo yet</span>' : '';
  const meta = `${isPrd ? '' : `<span class="kind">${esc(String(fm.kind ?? '').replace(/_/g, ' '))}</span>`}${esc(fm.key)}${vtxt ? ` ${esc(vtxt)}` : ''}${comments}${remote}${ss ? ` <span class="st">· <span class="${ss.cls}">${ss.text}</span></span>` : ''}`;
  return `<details class="row${wash || deliveryWash(st.delivery)}"${expanded ? ' open' : ''}><summary><div class="main">${more ? '<button type="button" class="fold" aria-label="Fold"></button>' : '<span class="fold"></span>'}<span class="title">${titleLink(url, title, fm.key, 't')}</span><span class="meta">${meta}</span>${acs.length && !expanded && minis ? `<span class="mini" aria-hidden="true">${mini.join('')}</span>` : ''}<span class="status">${pin ? pinButton(pin) : ''}${pill(s)}</span>${prog}${score}${rowWork(work, status)}</div></summary>${more ? `<div class="more">${more}</div>` : ''}</details>`;
}

/** Pins the PRD to the rig (the page's script asks the plugin, act 'pin'); shown only with the app's bridge. Empty key = unpin. */
const pinButton = (key) => `<button type="button" class="pin${key ? '' : ' on'}" data-pin="${esc(key)}">${key ? 'Pin' : 'Unpin'}</button>`;

/** The document viewer's code, for pages the app gives its bridge (window.PocketRig); without it the page is as before. */
const DOC_SCRIPT = `<script>var mdParse=${mdParse.toString()};var mdDom=${mdDom.toString()};var acDetails=${acDetails.toString()};(${docClient.toString()})();</script>`;

/** The fold chevron toggles its row; a click anywhere else on the row follows the title's link (stretched over the row). */
const FOLD = `<script>document.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('.fold');if(!b)return;e.preventDefault();var d=b.closest('details');if(d)d.open=!d.open})</script>`;

// ---- the Caliber server: read tools only ------------------------------------------------------------------------

/**
 * Everything this file may send. The token can do more than read, so these lists are the guard: send() checks them. The tab
 * itself only reads; the three comment tools are allowed only on the page's request path (`act`), where the person typed the
 * comment and tapped Post, Reply or Resolve. Approving, saving specs, delivery and checks are never sent.
 */
const METHODS = Object.freeze(['initialize', 'notifications/initialized']);
const READ_TOOLS = Object.freeze(['get_project', 'read_spec', 'get_check_status', 'list_findings', 'list_comments', 'get_deliverable']);
const COMMENT_TOOLS = Object.freeze(['add_comment', 'reply_comment', 'resolve_comment']);
export const allowed = (method, params, comments = false) => METHODS.includes(method)
  || (method === 'tools/call' && (READ_TOOLS.includes(params?.name) || (comments && COMMENT_TOOLS.includes(params?.name))));
/** The one place a request leaves: refuses anything not allowed. `post(body)` → {status, text}. */
export async function send(post, body, comments = false) {
  if (!allowed(body.method, body.params, comments)) throw new Error('refused');
  return post(body);
}

/** A tool error Caliber explains (isError with text): its words are safe to show, unlike a transport error's. */
class CaliberSaid extends Error {}

/**
 * Opens an MCP session and returns `tool(name, args)` → the reply's data; every call carries project=<slug>. With `comments`,
 * the comment tools are allowed too, and a tool error throws CaliberSaid with Caliber's words.
 */
async function connect(post, slug, comments = false) {
  let n = 0;
  const rpc = async (method, params, note = false) => {
    const r = await send(post, { jsonrpc: '2.0', ...(note ? {} : { id: ++n }), method, params }, comments);
    if (r.status >= 400) throw new Error('http');
    return note ? null : rpcBody(r.text);
  };
  await rpc('initialize', { protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name: 'pocketrig-caliber', version: '8' } });
  await rpc('notifications/initialized', {}, true);
  return async (name, args) => {
    const res = await rpc('tools/call', { name, arguments: { project: slug, ...args } });
    const r = res?.result ?? res;
    if (comments && (r?.isError || res?.error)) {
      const said = (r?.content ?? []).filter((c) => c.type === 'text').map((c) => c.text).join(' ') || res?.error?.message || 'Caliber refused';
      throw new CaliberSaid(String(said).slice(0, 300));
    }
    return toolData(res);
  };
}

/**
 * The token for project `slug`, or {note}: 'missing' (no file, no line for this slug) or 'perms' (group/world readable: not
 * used). Blank lines and `#` lines are skipped. One line that is one word with no `:` is a bare token, used for any project
 * (as before). Otherwise a line holds `slug:token` pairs separated by spaces (the app's field is one line; split at the
 * first `:`), or is `slug token`. Only the first pair whose slug equals `slug` exactly is used.
 */
export function readToken(file = process.env.PR_SECRET_FILE, slug = null) {
  if (!file) return { note: 'missing' };
  try {
    if (statSync(file).mode & 0o077) return { note: 'perms' };
    const lines = readFileSync(file, 'utf8').split(/\r?\n/).map((l) => l.trim()).filter((l) => l && !l.startsWith('#'));
    if (lines.length === 1 && !/[\s:]/.test(lines[0])) return { token: lines[0] };
    for (const l of lines) {
      const words = l.split(/\s+/);
      const pairs = l.includes(':') ? words.filter((w) => w.includes(':')).map((w) => [w.slice(0, w.indexOf(':')), w.slice(w.indexOf(':') + 1)])
        : words.length === 2 ? [words] : [];
      for (const [s, token] of pairs) if (s && token && s === slug) return { token }; // the first pair for the slug; an empty slug or token is skipped
    }
    return { note: 'missing' };
  } catch { return { note: 'missing' }; }
}

/** The JSON a tools/call result carries: structuredContent, else the first text part parsed. */
export function toolData(res) {
  const r = res?.result ?? res;
  if (r?.structuredContent) return r.structuredContent;
  for (const c of r?.content ?? []) if (c.type === 'text') { try { return JSON.parse(c.text); } catch { /* not JSON */ } }
  return null;
}

/** A JSON-RPC reply from a JSON body or a text/event-stream body (last `data:` line that parses). */
export function rpcBody(text) {
  try { return JSON.parse(text); } catch { /* maybe SSE */ }
  for (const d of text.split(/\r?\n/).filter((l) => l.startsWith('data:')).map((l) => l.slice(5).trim()).reverse()) {
    try { return JSON.parse(d); } catch { /* next */ }
  }
  return null;
}

/** Open criterion threads per AC from a list_comments reply: {'AC-31': 2}. Resolved and text threads do not count; bodies are never read. */
export function criterionThreads(reply) {
  const out = {};
  for (const t of Array.isArray(reply?.threads) ? reply.threads : []) {
    if (t?.kind === 'criterion' && t.status === 'open' && /^AC-\d+$/.test(t.criterion ?? '')) out[t.criterion] = (out[t.criterion] ?? 0) + 1;
  }
  return out;
}

/**
 * Per AC, its open criterion threads with their comments (author, date, body capped at 1500 characters) and the count of resolved
 * ones. Bodies are data: they only ever reach the page as text, inside the escaped sheet blob.
 */
export function criterionDiscussion(reply) {
  const out = {};
  const str = (x, n) => (typeof x === 'string' ? x.slice(0, n) : '');
  for (const t of Array.isArray(reply?.threads) ? reply.threads : []) {
    if (t?.kind !== 'criterion' || !/^AC-\d+$/.test(t.criterion ?? '')) continue;
    const d = (out[t.criterion] ??= { open: [], resolved: 0 });
    if (t.status === 'resolved') d.resolved++;
    else if (t.status === 'open' && d.open.length < 10) {
      d.open.push({ outdated: t.outdated === true, comments: (Array.isArray(t.comments) ? t.comments : []).slice(0, 20).map((c) => ({
        author: str(c?.author, 80), at: str(c?.created_at, 10), body: str(c?.body, 1500), more: typeof c?.body === 'string' && c.body.length > 1500 })) });
    }
  }
  return out;
}

/** Only what the page shows from a read_spec reply; `content` (the whole spec) is never kept. */
export function specStatus(d) {
  const out = {};
  if (typeof d?.status === 'string') out.status = d.status;
  if (typeof d?.delivery_status === 'string') out.delivery = d.delivery_status;
  if (Number.isInteger(d?.open_threads)) out.open_threads = d.open_threads;
  if (Number.isInteger(d?.version)) out.version = d.version;
  if (Number.isInteger(d?.approved_version)) out.approved_version = d.approved_version;
  if (typeof d?.url === 'string') out.url = d.url;
  return out;
}

/**
 * Caliber's per-AC verdicts from a get_check_status reply (`checks.conformance`, looked for beside `change` too), or null
 * without verdicts (not_linked). Keeps ids, statuses, short notes, scores and out-of-scope summaries; never paths.
 */
export const USABLE_STATES = ['done', 'low', 'stale', 'waived', 'not_required'];
export function conformanceOf(reply) {
  const c = reply?.checks?.conformance ?? reply?.change?.checks?.conformance ?? reply?.conformance;
  if (!c || typeof c !== 'object') return null;
  const v = c.verdicts && typeof c.verdicts === 'object' ? c.verdicts : null;
  const state = typeof c.state === 'string' ? c.state : '';
  if (!v && !state) return null;
  const n = (x) => (Number.isInteger(x) ? x : 0);
  const note = (u) => (typeof u?.note === 'string' ? u.note.slice(0, 400) : '');
  const id = (u) => (typeof u === 'string' ? u : u?.id);
  return {
    state,
    hasVerdicts: !!v,
    usable: !!v && (!state || USABLE_STATES.includes(state)), // verdicts count only in these states (state is read first)
    spec_key: typeof c.spec_key === 'string' ? c.spec_key : '',
    set_key: typeof reply?.spec_set?.key === 'string' ? reply.spec_set.key : '', // the PRD a tech spec's check counts toward
    score: Number.isFinite(c.score) ? c.score : null,
    min: Number.isFinite(c.min) ? c.min : null,
    head_sha: typeof c.head_sha === 'string' ? c.head_sha : '',
    independence: typeof c.independence === 'string' ? c.independence : '',
    verdicts: { met: n(v?.met), violated: n(v?.violated), missing: n(v?.missing), unclear: n(v?.unclear), elsewhere: n(v?.elsewhere) },
    unmet: (Array.isArray(c.unmet) ? c.unmet : []).filter((u) => /^AC-\d+$/.test(id(u) ?? ''))
      .map((u) => ({ id: id(u), status: ['violated', 'missing', 'unclear'].includes(u?.status) ? u.status : 'unclear', note: note(u) })),
    elsewhere: (Array.isArray(c.elsewhere) ? c.elsewhere : []).filter((u) => /^AC-\d+$/.test(id(u) ?? '')).map((u) => ({ id: id(u), note: note(u) })), // entry shape inferred like unmet; id alone is fine
    outOfScope: (Array.isArray(c.not_asked_for?.items) ? c.not_asked_for.items : []).map((i) => i?.summary).filter((x) => typeof x === 'string').map((x) => x.slice(0, 200)),
  };
}

/** The check state and open code findings: label, PR, count, and per AC the titles of open conformance findings naming it. */
export function checkStatus(statusReply, findingsReply) {
  const ch = statusReply?.change;
  const out = {};
  if (typeof ch?.display?.label === 'string') out.label = ch.display.label;
  if (Number.isInteger(ch?.pr_number)) Object.assign(out, { pr: ch.pr_number, repo: ch.repo });
  out.conformance = conformanceOf(statusReply);
  const list = findingsReply?.findings;
  if (Array.isArray(list)) {
    out.open = list.length;
    out.acs = {};
    for (const f of list) {
      if (f.category !== 'conformance') continue;
      for (const n of new Set(`${f.title ?? ''} ${f.description ?? ''}`.match(/AC-\d+/g) ?? [])) (out.acs[n] ??= []).push(String(f.title ?? ''));
    }
  }
  return out;
}

/**
 * Ask the server about `keys` (read_spec, in parallel) and, for the rig screen, the branch's check (get_check_status,
 * then list_findings when it has a PR). Every call carries project=<slug>. Any failure → null: no error text leaves,
 * so no token can. `post(body)` returns {status, text}; the real one is httpPost.
 */
export async function serverStatus({ slug, keys, check, branches = [], commentKeys = [], deliverables = [], refine = null }, post) {
  const t0 = Date.now();
  try {
    const tool = await connect(post, slug);
    // every spec's status, version and delivery in one call; read_spec only for a spec it does not list
    const { specs, catalog } = projectSpecs(await tool('get_project', { specs: true }));
    // the rig's PRD as the page will match it, with the catalog: only that one's text and checks are added (additive, own try)
    const bodies = {};
    try {
      const more = refine?.(catalog);
      if (more) {
        deliverables = more.deliverables; // the guess made without the catalog is dropped
        for (const k of more.bodies.slice(0, 1)) { const r = await tool('read_spec', { key: k }); if (typeof r?.content === 'string') bodies[k] = r.content.slice(0, 400_000); }
      }
    } catch { /* the page matches without it */ }
    const missing = keys.filter((k) => !specs[k]).slice(0, MAX_SPECS);
    for (const [k, st] of await Promise.all(missing.map(async (k) => [k, specStatus(await tool('read_spec', { key: k }))]))) if (Object.keys(st).length) specs[k] = st;
    const replies = await Promise.all(commentKeys.map(async (k) => [k, await tool('list_comments', { key: k, state: 'all' })]));
    for (const [k, r] of replies) {
      if (!Array.isArray(r?.threads)) continue;
      (specs[k] ??= {}).open_threads = r.threads.filter((t) => t?.status === 'open').length;
    }
    const threads = Object.fromEntries(replies.map(([k, r]) => [k, criterionThreads(r)]));
    const discussion = Object.fromEntries(replies.map(([k, r]) => [k, criterionDiscussion(r)]));
    const checkOf = async (b) => {
      const reply = await tool('get_check_status', { head_branch: b.name, head_sha: b.sha, base_branch: b.base });
      const cs = reply?.change;
      return [b.name, { conformance: conformanceOf(reply), pr: Number.isInteger(cs?.pr_number) ? cs.pr_number : null, state: typeof cs?.state === 'string' ? cs.state : null, repo: typeof cs?.repo === 'string' ? cs.repo : null, label: typeof cs?.display?.label === 'string' ? cs.display.label : null }];
    };
    const brs = Object.fromEntries(await Promise.all(branches.map(checkOf)));
    let chk = null;
    if (check) {
      const cs = await tool('get_check_status', { head_branch: check.branch, head_sha: check.sha, base_branch: check.base });
      const pr = cs?.change?.pr_number;
      chk = { ...checkStatus(cs, pr ? await tool('list_findings', { pr_number: pr, status: 'counts_as_open', kind: 'code' }) : null), sha: check.sha };
    }
    // strictly additive and last: the deliverables' PR checks may fail or run late, and then only that PRD loses them; they
    // never remove what the calls above found (a throw in here once nulled the whole fetch and left every view plain)
    let dels = {};
    if (deliverables.length && Date.now() - t0 < PR_PHASE_STARTS_BEFORE) {
      try { dels = await deliverableChecks(tool, deliverables); } catch { dels = {}; }
    }
    return { specs, catalog, bodies, threads, discussion, check: chk, branches: brs, deliverables: dels, fetched_at: new Date().toISOString().slice(0, 16) + 'Z' };
  } catch { return null; }
}

/**
 * Caliber's coverage per PRD, as its deliverable page shows it: `criteria` (met of all) and each linked PR with its check's
 * per-AC verdicts. Most of a delivered PRD's work is in merged PRs whose branches are gone, so local branches alone miss it.
 * One get_deliverable per PRD, then get_check_status per PR (MAX_PR_CHECKS, open first, then newest merged).
 */
export async function deliverableChecks(tool, keys) {
  if (!keys.length) return {};
  const n = (x) => (Number.isInteger(x) ? x : 0);
  const got = await Promise.all(keys.map(async (k) => [k, await tool('get_deliverable', { key: k }).catch(() => null)]));
  const out = {};
  const prs = [];
  for (const [k, d] of got) {
    if (!d || typeof d !== 'object') continue;
    const cr = d.criteria && typeof d.criteria === 'object' ? { met: n(d.criteria.met), of: n(d.criteria.of), not_met: n(d.criteria.not_met), unclaimed: n(d.criteria.unclaimed) } : null;
    const list = (Array.isArray(d.tracks) ? d.tracks : []).flatMap((t) => (Array.isArray(t?.prs) ? t.prs : []))
      .filter((p) => Number.isInteger(p?.number) && typeof p?.repo === 'string')
      .map((p) => ({ pr: p.number, repo: p.repo, state: typeof p.state === 'string' ? p.state : null, label: typeof p.check === 'string' ? p.check : null, at: typeof p.merged_at === 'string' ? p.merged_at : '', conformance: null }));
    out[k] = { criteria: cr, prs: list };
    prs.push(...list);
  }
  // round-robin over the PRDs, each one's open PRs then newest merged, so a cap never leaves a PRD with none
  const order = (l) => [...l].sort((a, b) => (b.state === 'open') - (a.state === 'open') || b.at.localeCompare(a.at));
  const queues = Object.values(out).map((d) => order(d.prs));
  const seen = new Map();
  for (let i = 0; seen.size < MAX_PR_CHECKS && queues.some((q) => i < q.length); i++) {
    for (const q of queues) { const p = q[i]; const id = p && `${p.repo}#${p.pr}`; if (p && !seen.has(id) && seen.size < MAX_PR_CHECKS) seen.set(id, p); }
  }
  const replies = await Promise.all([...seen.values()].map(async (p) => [`${p.repo}#${p.pr}`, await tool('get_check_status', { pr_number: p.pr, repo: p.repo }).catch(() => null)]));
  const conf = Object.fromEntries(replies.map(([id, r]) => [id, conformanceOf(r)]));
  for (const d of Object.values(out)) for (const p of d.prs) p.conformance = conf[`${p.repo}#${p.pr}`] ?? null;
  return out;
}

/**
 * A get_project(specs=true) reply → per key the status the page shows, and the catalog of every spec Caliber has (so a spec
 * that is not in .caliber/specs yet still gets a row). Links come from the reply's spec_url template, http(s) only.
 */
export function projectSpecs(reply) {
  const list = Array.isArray(reply?.specs) ? reply.specs.filter((x) => typeof x?.key === 'string' && /^[\w.-]{1,100}$/.test(x.key)) : [];
  const tpl = typeof reply?.spec_url === 'string' && /^https?:\/\//.test(reply.spec_url) && reply.spec_url.includes('{key}') ? reply.spec_url : null;
  const url = (k) => (tpl ? tpl.replace('{key}', encodeURIComponent(k)) : undefined);
  const specs = Object.fromEntries(list.map((x) => [x.key, specStatus({ ...x, url: typeof x.url === 'string' ? x.url : url(x.key) })]));
  const catalog = list.map((x) => ({ key: x.key, kind: str(x.kind, 30), title: str(x.title, 300), status: str(x.status, 30), version: Number.isInteger(x.version) ? x.version : null, resource: url(x.key) ?? '' }));
  return { specs, catalog };
}

/**
 * Local specs plus those only Caliber has (from get_project's catalog), as load() items. A server-only spec has no body and
 * `remote: true`; its parent is guessed from the key (`<prd>-tech`, `<prd>-plan` under `<prd>-tech` when there is one).
 */
export function withCatalog(specs, catalog) {
  if (!Array.isArray(catalog) || !catalog.length) return specs;
  const have = new Set(specs.map((s) => s.fm.key));
  const all = [...have, ...catalog.map((c) => c.key)];
  const extra = catalog.filter((c) => !have.has(c.key)).map((c) => {
    const base = c.key.replace(/-(tech|plan)$/, '');
    const parent = c.kind === 'tech_spec' && all.includes(base) && base !== c.key ? base
      : c.kind === 'plan' ? (all.includes(`${base}-tech`) ? `${base}-tech` : all.includes(base) && base !== c.key ? base : '') : '';
    return { fm: { key: c.key, kind: c.kind, title: c.title || c.key, status: c.status, version: c.version == null ? '' : String(c.version), parent, resource: c.resource }, body: '', remote: true };
  });
  return [...specs, ...extra];
}

/** The real transport: POST to the Caliber MCP endpoint with the bearer token, 10 s for the whole exchange. */
export function httpPost(token, deadline = AbortSignal.timeout(10_000)) {
  let session = null;
  return async (body) => {
    const r = await fetch(MCP, {
      method: 'POST', signal: deadline,
      headers: { 'content-type': 'application/json', accept: 'application/json, text/event-stream', authorization: `Bearer ${token}`, ...(session ? { 'mcp-session-id': session } : {}) },
      body: JSON.stringify(body),
    });
    session = r.headers.get('mcp-session-id') ?? session;
    return { status: r.status, text: await r.text() };
  };
}

// ---- documents: the spec itself, read and discussed in the page --------------------------------------------------

/**
 * Markdown → a plain tree, no HTML anywhere: the page builds elements from it with textContent only. Self-contained (it is
 * sent to the page as its source text). Blocks: {t:'h',n,c,s} {t:'p',c} {t:'code',x} {t:'ul'|'ol',items:[[blocks]]}
 * {t:'table',head:[c],rows:[[c]]} {t:'quote',c:[blocks]} {t:'hr'}. Inline: text | {t:'b'|'i',c} | {t:'code',x} | {t:'a',href,c};
 * a link is kept only when it is http(s).
 */
export function mdParse(src) {
  var LI = /^(\s*)([-*+]|\d{1,9}[.)])(\s+|$)/;
  var FENCE = /^\s*(`{3,}|~{3,})/;
  var HEAD = /^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$/;
  var HR = /^\s{0,3}([-*_])(\s*\1){2,}\s*$/;
  var SEP = /^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$/;
  var indent = function (l) { return /^\s*/.exec(l)[0].replace(/\t/g, '    ').length; };
  var isTable = function (ls, i) { return ls[i].indexOf('|') >= 0 && i + 1 < ls.length && SEP.test(ls[i + 1]) && ls[i + 1].indexOf('-') >= 0; };
  var starts = function (ls, i) { var l = ls[i]; return FENCE.test(l) || HEAD.test(l) || HR.test(l) || /^\s*>/.test(l) || LI.test(l) || isTable(ls, i); };

  function closeAt(s, mk, from) {
    for (var j = from; j < s.length; j++) {
      if (s[j] === '\\') { j++; continue; }
      if (s[j] === '`') { var e = s.indexOf('`', j + 1); if (e > 0) { j = e; continue; } }
      if (s.substr(j, mk.length) === mk && s[j - 1] !== ' ' && (mk.length === 2 || (s[j + 1] !== mk && s[j - 1] !== mk))) return j;
    }
    return -1;
  }
  function inl(s) {
    var out = [], buf = '', i = 0, m;
    var flush = function () { if (buf) { out.push(buf); buf = ''; } };
    while (i < s.length) {
      var c = s[i], rest = s.slice(i);
      if (c === '\\' && /[\\`*_[\]()#+\-.!|>~{}]/.test(s[i + 1] || '')) { buf += s[i + 1]; i += 2; continue; }
      if (c === '`') {
        var k = 1; while (s[i + k] === '`') k++;
        var e = s.indexOf(s.substr(i, k), i + k);
        if (e > 0) { flush(); out.push({ t: 'code', x: s.slice(i + k, e).replace(/^ (.*) $/, '$1') }); i = e + k; continue; }
        buf += s.substr(i, k); i += k; continue;
      }
      if (c === '[' && (m = /^\[((?:[^\]\\]|\\.)*)\]\(\s*<?((?:[^()\s<>]|\([^()\s]*\))+)>?(?:\s+"[^"]*")?\s*\)/.exec(rest))) {
        flush();
        var kids = inl(m[1]);
        if (/^https?:\/\//i.test(m[2])) out.push({ t: 'a', href: m[2], c: kids }); else out.push.apply(out, kids);
        i += m[0].length; continue;
      }
      if ((c === 'h' || c === 'H') && !/\w/.test(s[i - 1] || '') && (m = /^https?:\/\/[^\s<>()]*[^\s<>().,;:!?'"*_]/i.exec(rest))) {
        flush(); out.push({ t: 'a', href: m[0], c: [m[0]] }); i += m[0].length; continue;
      }
      if (c === '*' || c === '_') {
        var two = s[i + 1] === c, mk = two ? c + c : c;
        var open = s[i + mk.length];
        if (open && open !== ' ' && !(c === '_' && /\w/.test(s[i - 1] || ''))) {
          var end = closeAt(s, mk, i + mk.length + 1);
          if (end > 0 && !(c === '_' && /\w/.test(s[end + mk.length] || ''))) {
            flush(); out.push({ t: two ? 'b' : 'i', c: inl(s.slice(i + mk.length, end)) }); i = end + mk.length; continue;
          }
        }
        buf += mk; i += mk.length; continue;
      }
      buf += c; i++;
    }
    flush();
    return out;
  }
  var text = function (c) { return c.map(function (x) { return typeof x === 'string' ? x : x.x != null ? x.x : text(x.c); }).join(''); };
  function cells(l) {
    var t = l.trim().replace(/^\|/, '').replace(/\|$/, '');
    var out = [], cur = '', tick = false;
    for (var j = 0; j < t.length; j++) {
      if (t[j] === '\\' && t[j + 1] === '|') { cur += '|'; j++; continue; }
      if (t[j] === '`') tick = !tick;
      if (t[j] === '|' && !tick) { out.push(cur.trim()); cur = ''; continue; }
      cur += t[j];
    }
    out.push(cur.trim());
    return out.map(inl);
  }
  function list(ls, i, out) {
    var m0 = LI.exec(ls[i]), base = indent(ls[i]), ordered = /\d/.test(m0[2]), items = [];
    while (i < ls.length) {
      var m = LI.exec(ls[i]);
      if (!m || Math.abs(indent(ls[i]) - base) > 1 || /\d/.test(m[2]) !== ordered) break;
      var w = m[0].length, body = [ls[i].slice(w)];
      i++;
      while (i < ls.length) {
        var l = ls[i];
        if (!l.trim()) {
          var j = i + 1; while (j < ls.length && !ls[j].trim()) j++;
          if (j < ls.length && indent(ls[j]) > base + 1) { body.push(''); i++; continue; }
          break;
        }
        var ind = indent(l);
        if (ind > base + 1) { body.push(l.replace(/^\s+/, '').length && ind >= w ? l.slice(w) : l.slice(Math.min(ind, base + 2))); i++; continue; }
        if (starts(ls, i)) break;
        body.push(l.trim()); i++;
      }
      items.push(blocks(body));
      var k = i; while (k < ls.length && !ls[k].trim()) k++;
      if (k < ls.length && k > i && LI.test(ls[k]) && Math.abs(indent(ls[k]) - base) <= 1) i = k;
    }
    out.push({ t: ordered ? 'ol' : 'ul', items: items });
    return i;
  }
  function blocks(ls) {
    var out = [], i = 0, m;
    while (i < ls.length) {
      var l = ls[i];
      if (!l.trim()) { i++; continue; }
      if ((m = FENCE.exec(l))) {
        var code = []; i++;
        while (i < ls.length && !(ls[i].trim().indexOf(m[1]) === 0)) code.push(ls[i++]);
        i++; out.push({ t: 'code', x: code.join('\n') }); continue;
      }
      if ((m = HEAD.exec(l))) { var c = inl(m[2]); out.push({ t: 'h', n: m[1].length, c: c, s: text(c) }); i++; continue; }
      if (HR.test(l)) { out.push({ t: 'hr' }); i++; continue; }
      if (isTable(ls, i)) {
        var head = cells(l), rows = []; i += 2;
        while (i < ls.length && ls[i].trim() && ls[i].indexOf('|') >= 0) rows.push(cells(ls[i++]));
        out.push({ t: 'table', head: head, rows: rows }); continue;
      }
      if (/^\s*>/.test(l)) {
        var q = [];
        while (i < ls.length && /^\s*>/.test(ls[i])) q.push(ls[i++].replace(/^\s*>\s?/, ''));
        out.push({ t: 'quote', c: blocks(q) }); continue;
      }
      if (LI.test(l)) { i = list(ls, i, out); continue; }
      var para = [l.trim()]; i++;
      while (i < ls.length && ls[i].trim() && !starts(ls, i)) para.push(ls[i++].trim());
      out.push({ t: 'p', c: inl(para.join('\n')) });
    }
    return out;
  }
  return blocks(String(src == null ? '' : src).replace(/\r\n?/g, '\n').split('\n'));
}

/**
 * mdParse's tree → DOM nodes, text only (textContent, http(s) links). Self-contained: sent to the page as its source. `hook(block,
 * element)` (optional) sees each block element as it is made, for the viewer to anchor threads.
 */
export function mdDom(tree, hook) {
  function el(t, c) { var e = document.createElement(t); if (c) e.className = c; return e; }
  function inline(c, into) {
    c.forEach(function (x) {
      if (typeof x === 'string') into.appendChild(document.createTextNode(x));
      else if (x.t === 'code') { var k = el('code'); k.textContent = x.x; into.appendChild(k); }
      else if (x.t === 'a') { var a = el('a'); if (/^https?:\/\//i.test(x.href)) a.href = x.href; inline(x.c, a); into.appendChild(a); }
      else { var e = el(x.t === 'b' ? 'strong' : 'em'); inline(x.c, e); into.appendChild(e); }
    });
    return into;
  }
  function blocks(list, into) {
    list.forEach(function (b) {
      var e;
      if (b.t === 'h') { e = el('h' + Math.min(b.n + 1, 6), 'mh'); inline(b.c, e); }
      else if (b.t === 'p') e = inline(b.c, el('p'));
      else if (b.t === 'code') { e = el('pre'); e.textContent = b.x; }
      else if (b.t === 'hr') e = el('hr');
      else if (b.t === 'quote') { e = el('blockquote'); blocks(b.c, e); }
      else if (b.t === 'table') {
        e = el('div', 'tw');
        var tb = el('table'), th = el('thead'), tr = el('tr'), tbody = el('tbody');
        b.head.forEach(function (c) { tr.appendChild(inline(c, el('th'))); });
        th.appendChild(tr); tb.appendChild(th);
        b.rows.forEach(function (r) { var row = el('tr'); r.forEach(function (c) { row.appendChild(inline(c, el('td'))); }); tbody.appendChild(row); });
        tb.appendChild(tbody); e.appendChild(tb);
      } else if (b.t === 'ul' || b.t === 'ol') {
        e = el(b.t);
        b.items.forEach(function (it) { var li = el('li'); blocks(it, li); e.appendChild(li); if (hook) hook({ t: 'li', item: it }, li); });
      }
      if (!e) return;
      into.appendChild(e);
      if (hook) hook(b, e);
    });
    return into;
  }
  return blocks(tree, document.createDocumentFragment());
}

/**
 * The page's document viewer, run in the page (sent as its source text, with mdParse and mdDom beside it). Only when the app gives
 * the page its `PocketRig` channel: a tap on a spec opens it here instead of Caliber, with its PRD / tech / plan tabs, its state,
 * and its threads beside the text they are about (in the margin when there is room). Select text to comment on it; Reply and
 * Resolve under each thread. Everything from the spec or Caliber is set with textContent; links only when http(s).
 */
function docClient() {
  var B = window.PocketRig;
  if (!B) return;
  document.documentElement.classList.add('bridge');
  var seq = 0, wait = {}, cache = {}, drafts = {}, view = null, cur = null, pop = null, sheetEl = null;
  window.pocketRigReply = function (r) {
    var w = wait[r.id]; if (!w) return; delete wait[r.id]; clearTimeout(w.t);
    if (r.ok) { try { w.ok(JSON.parse(r.text)); } catch (e) { w.no('The plugin gave an answer the page could not read.'); } } else w.no(r.error || 'Failed');
  };
  function ask(action, args) {
    return new Promise(function (ok, no) {
      var id = 'r' + (++seq);
      wait[id] = { ok: ok, no: no, t: setTimeout(function () { if (wait[id]) { delete wait[id]; no('No answer from the host.'); } }, 45000) };
      B.postMessage(JSON.stringify({ id: id, action: action, args: args || {} }));
    });
  }
  function el(t, c, x) { var e = document.createElement(t); if (c) e.className = c; if (x != null) e.textContent = x; return e; }
  function btn(c, x, f) { var b = el('button', c, x); b.type = 'button'; b.onclick = function (e) { e.preventDefault(); e.stopPropagation(); f(b, e); }; return b; }
  function lnk(href, x, c) { var a = el('a', c || '', x); if (/^https?:\/\//i.test(href || '')) a.href = href; return a; }
  function words(s) { return String(s || '').replace(/_/g, ' '); }
  function norm(s) { return String(s || '').toLowerCase().replace(/[`*_]/g, '').replace(/\s+/g, ' ').trim(); }
  function bare(s) { return norm(s).replace(/^[\d.]+\s+/, ''); }
  function plain(c) { return c.map(function (x) { return typeof x === 'string' ? x : x.x != null ? x.x : plain(x.c); }).join(''); }
  var KIND = { prd: 'PRD', tech_spec: 'Tech spec', plan: 'Plan', brief: 'Brief' };
  var STEPS = ['not_started', 'in_progress', 'implemented', 'deployed', 'verified'];

  /** A comment we posted from a selection starts with the quote as "> " lines: split it back out. */
  function splitQuote(body) {
    var m = /^((?:> ?[^\n]*\n?)+)\n*([\s\S]*)$/.exec(body || '');
    return m ? { quote: m[1].replace(/^> ?/gm, '').trim(), rest: m[2] } : { quote: '', rest: body || '' };
  }
  function quoteOf(t) { return t.quote || (t.comments && t.comments[0] ? splitQuote(t.comments[0].body).quote : ''); }

  function close() { hidePop(); closeSheet(); if (view) { view.remove(); view = null; cur = null; document.body.style.overflow = ''; } }
  document.addEventListener('keydown', function (e) {
    if (e.key !== 'Escape' || !view) return;
    if (sheetEl) { closeSheet(); return; }
    var sh = document.getElementById('sheet'); if (!(sh && sh.classList.contains('on'))) close();
  });

  function open(key, focus) {
    if (!view) {
      view = el('div', 'doc'); view.setAttribute('role', 'dialog'); document.body.appendChild(view); document.body.style.overflow = 'hidden';
      view.addEventListener('scroll', hidePop);
    }
    hidePop(); closeSheet();
    cur = { key: key, focus: focus || null };
    if (cache[key]) { draw(cache[key]); return; }
    view.textContent = '';
    view.appendChild(bar(null));
    view.appendChild(el('p', 'dnote', 'Loading ' + key + '…'));
    ask('doc', { key: key, checks: !Object.keys(pageVerdicts(key).acs).length }).then(function (d) { cache[key] = d; if (cur && cur.key === key) draw(d); }, function (err) {
      if (!cur || cur.key !== key) return;
      view.textContent = ''; view.appendChild(bar(null));
      view.appendChild(el('p', 'dnote bad', String(err)));
      var r = el('div', 'dnote'); r.appendChild(btn('dbtn', 'Retry', function () { open(key, focus); })); view.appendChild(r);
    });
  }
  window.caliberOpen = open;
  // Pin / Unpin a PRD for this rig: the plugin saves it; the row moves to the top here and the next refresh draws it as the rig's PRD
  document.addEventListener('click', function (e) {
    var b = e.target.closest && e.target.closest('[data-pin]');
    if (!b) return;
    e.preventDefault(); e.stopPropagation();
    if (b.disabled) return;
    var key = b.getAttribute('data-pin') || '', was = b.textContent;
    b.disabled = true; b.textContent = '…';
    var said = document.querySelector('.cb .pinsaid');
    if (said) said.remove();
    function say(text, at, bad) { var x = el('p', 'note pinsaid' + (bad ? ' bad' : ''), text); at.parentNode.insertBefore(x, at); return x; }
    ask('pin', { key: key }).then(function () {
      [].slice.call(document.querySelectorAll('[data-pin]')).forEach(function (o) { if (o !== b && o.getAttribute('data-pin')) { o.disabled = false; o.textContent = 'Pin'; } });
      var row = b.closest('.row'), first = document.querySelector('.cb > .row, .cb > .grp, .cb > details.others');
      if (key && row && first) { first.parentNode.insertBefore(row, first); b.textContent = 'Pinned'; say('Pinned to this rig. Pull down to refresh and load its checks.', row); }
      else { b.textContent = key ? 'Pinned' : 'Unpinned'; say(key ? 'Pinned. Pull down to refresh.' : 'Unpinned. Pull down to refresh.', b.closest('.note') || b.closest('.row') || b); }
    }, function (err) { b.disabled = false; b.textContent = was; say(String(err), b.closest('.row') || b.closest('.note') || b, true); });
  }, true);
  /** One AC's markdown and section, from the spec as the viewer loads it (latest text): for the sheet when the page left it out. */
  window.caliberAcText = function (key, n) {
    return (cache[key] ? Promise.resolve(cache[key]) : ask('doc', { key: key }).then(function (d) { cache[key] = d; return d; }))
      .then(function (d) { return acDetails(d.markdown || '')[n] || null; });
  };

  function bar(d) {
    var b = el('div', 'dbar');
    b.appendChild(btn('dback', '‹ Back', close));
    b.appendChild(el('span', 'dtitle', d ? (KIND[d.kind] || words(d.kind)) + ' · ' + d.key : ''));
    if (d) {
      b.appendChild(btn('dbtn small', 'Contents', function () { var t = view.querySelector('.toc'); if (t) { t.open = !t.open; if (t.open) t.scrollIntoView({ block: 'start' }); } }));
      if (d.url) b.appendChild(lnk(d.url, 'Caliber ↗', 'dext'));
    }
    return b;
  }

  /**
   * The AC colours the page already shows for a PRD (its tiles, whichever view drew them) and its row's check line, so the
   * reading view says exactly what the row and sheet say. Without tiles (a grid-less page), the plugin works them out (docOf).
   */
  var VT = { met: 'Met', violated: 'Violated', missing: 'Missing', unclear: 'Unclear', elsewhere: 'In another PR', probable: 'Probably violated' };
  function pageVerdicts(key) {
    var acs = {};
    [].slice.call(document.querySelectorAll('.tile[data-id]')).forEach(function (t) {
      var id = t.getAttribute('data-id') || '', i = id.lastIndexOf('|');
      if (id.slice(0, i) !== key) return;
      var v = (t.className.split(' ')[1]) || 'none';
      acs[id.slice(i + 1)] = { v: v, t: t.title ? (t.title.split(' · ')[1] || VT[v] || '') : VT[v] || 'Not checked' };
    });
    var a = document.querySelector('.row a.t[data-key="' + key.split('"').join('') + '"]'), row = a && a.closest('.row'), w = row && row.querySelector('.v.wrap');
    return { acs: acs, line: w ? w.textContent : '' };
  }

  function counts(threads) { var o = 0, r = 0; (threads || []).forEach(function (t) { if (t.status === 'resolved') r++; else o++; }); return { open: o, resolved: r }; }

  function draw(d) {
    var keepTop = view.scrollTop, same = view.getAttribute('data-key') === d.key;
    hidePop();
    view.textContent = ''; view.setAttribute('data-key', d.key);
    view.appendChild(bar(d));
    if (d.family && d.family.length > 1) {
      var tabs = el('div', 'dtabs');
      d.family.forEach(function (f) {
        var many = d.family.filter(function (g) { return g.kind === f.kind; }).length > 1;
        var t = btn('dtab' + (f.key === d.key ? ' on' : ''), (KIND[f.kind] || words(f.kind)) + (many ? ' · ' + f.key : ''), function () { if (f.key !== d.key) open(f.key); });
        t.title = f.title || f.key;
        tabs.appendChild(t);
      });
      view.appendChild(tabs);
    }
    var page = el('article', 'dpage');
    view.appendChild(page);
    page.appendChild(el('h1', 'dh1', d.title || d.key));
    var pv = pageVerdicts(d.key), dv = d.verdicts || {};
    d.checkLine = pv.line || d.checkLine || '';
    page.appendChild(meta(d));
    var threads = d.threads || [], placed = {};
    var toc = el('details', 'toc'); toc.appendChild(el('summary', '', 'Contents'));
    var tocList = el('div', 'toclist'); toc.appendChild(tocList);

    // threads for one anchor: open ones as notes, resolved folded; a count chip on the anchor
    function notesFor(match) {
      var mine = threads.filter(function (t, i) { if (placed[i] || !match(t)) return false; placed[i] = true; return true; });
      if (!mine.length) return null;
      var open = mine.filter(function (t) { return t.status !== 'resolved'; });
      var notes = el('aside', 'notes');
      open.forEach(function (t) { notes.appendChild(threadCard(t, d)); });
      var res = mine.length - open.length;
      if (res) {
        var r = el('details', 'resd'); r.appendChild(el('summary', '', res + ' resolved'));
        mine.filter(function (t) { return t.status === 'resolved'; }).forEach(function (t) { r.appendChild(threadCard(t, d)); });
        notes.appendChild(r);
      }
      return { el: notes, open: open.length, threads: mine };
    }
    var md = el('div', 'md');
    var firstH1 = true, sections = [];
    var frag = mdDom(mdParse(d.markdown || ''), function (b, e) {
      if (b.t === 'h') {
        var skip = b.n === 1 && firstH1 && norm(b.s) === norm(d.title);
        if (b.n === 1) firstH1 = false;
        if (skip) { e.setAttribute('data-skip', '1'); return; }
        e.setAttribute('data-sec', b.s);
        sections.push({ el: e, name: b.s, level: b.n });
      } else if (b.t === 'li' && d.kind === 'prd') {
        var first = b.item[0], ac = first && first.t === 'p' ? /^(AC-\d+)\b/.exec(plain(first.c)) : null;
        if (ac) { e.className = 'ac'; e.id = 'ac-' + ac[1]; e.setAttribute('data-ac', ac[1]); }
      }
    });
    md.appendChild(frag);
    [].slice.call(md.querySelectorAll('[data-skip]')).forEach(function (h) { h.remove(); });
    // anchor threads: ACs first, then sections; notes go after the anchor element
    [].slice.call(md.querySelectorAll('li.ac')).forEach(function (li) {
      var id = li.getAttribute('data-ac');
      var n = notesFor(function (t) { return t.criterion === id; });
      if (n) { li.insertBefore(n.el, li.firstChild); li.classList.add('has'); }
      // its verdict, the same as its tile: a coloured edge and the state in words
      var x = pv.acs[id] || (dv[id] ? { v: dv[id], t: VT[dv[id]] || '' } : null);
      if (!x || x.v === 'none') return;
      li.classList.add('v-' + x.v);
      var p0 = li.querySelector(':scope > p');
      (p0 || li).appendChild(el('span', 'acv ' + x.v, x.t || VT[x.v] || x.v));
    });
    sections.forEach(function (s) {
      var n = notesFor(function (t) { return !t.criterion && t.section && (norm(t.section) === norm(s.name) || bare(t.section) === bare(s.name)); });
      if (n) { s.el.parentNode.insertBefore(n.el, s.el.nextSibling); s.el.appendChild(el('span', 'hcount', '💬 ' + n.open)); }
      s.threads = n ? n.threads : [];
      if (s.level <= 3) {
        var item = btn('tocitem l' + s.level, s.name, function () { s.el.scrollIntoView({ block: 'start' }); toc.open = false; });
        if (n && n.open) item.appendChild(el('span', 'tocn', ' 💬' + n.open));
        tocList.appendChild(item);
      }
    });
    if (tocList.childNodes.length > 2) page.appendChild(toc);

    // the whole spec's threads, and those whose section or AC is no longer in this text
    var top = el('section', 'disc');
    var hd = el('div', 'dhd');
    var c = counts(threads);
    hd.appendChild(el('span', '', c.open + ' open comment' + (c.open === 1 ? '' : 's') + (c.resolved ? ' · ' + c.resolved + ' resolved' : '')));
    if (d.canComment) hd.appendChild(btn('dbtn small', 'Comment on the spec', function () { compose({ kind: 'spec' }, 'the whole spec', ''); }));
    top.appendChild(hd);
    var rest = threads.filter(function (t, i) { return !placed[i]; });
    rest.filter(function (t) { return t.status !== 'resolved'; }).forEach(function (t) { top.appendChild(threadCard(t, d, true)); });
    var rres = rest.filter(function (t) { return t.status === 'resolved'; });
    if (rres.length) { var rd = el('details', 'resd'); rd.appendChild(el('summary', '', rres.length + ' resolved')); rres.forEach(function (t) { rd.appendChild(threadCard(t, d, true)); }); top.appendChild(rd); }
    if (d.canComment) top.appendChild(el('p', 'hint', 'Select any text to comment on it.'));
    else top.appendChild(el('p', 'hint', d.commentNote || 'Add a Caliber token in Settings > Plugins > Caliber to see and leave comments.'));
    page.appendChild(top);
    page.appendChild(md);
    highlight(md, sections, threads);
    if (same) view.scrollTop = keepTop;
    else if (cur && cur.focus) { var f = view.querySelector('#ac-' + cur.focus); if (f) { f.classList.add('focus'); f.scrollIntoView({ block: 'center' }); } cur.focus = null; }
    else view.scrollTop = 0;
    if (d.canComment) md.setAttribute('data-select', '1');
  }

  /** Marks the quoted text of each thread in its section (the first match within one text node), linked to its note. */
  function highlight(md, sections, threads) {
    threads.forEach(function (t) {
      var q = quoteOf(t); if (!q || q.length < 3) return;
      var scope = t.criterion ? md.querySelector('#ac-' + t.criterion) : null;
      var nodes = [];
      if (!scope && t.section) {
        var s = sections.filter(function (x) { return norm(x.name) === norm(t.section) || bare(x.name) === bare(t.section); })[0];
        if (s) { for (var n = s.el.nextSibling; n && !(n.matches && n.matches('.mh') && +n.tagName[1] <= +s.el.tagName[1]); n = n.nextSibling) nodes.push(n); }
      }
      if (!nodes.length) nodes = [scope || md];
      var re = new RegExp(q.trim().slice(0, 200).split(/\s+/).map(function (w) { return w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); }).join('\\s+'));
      for (var i = 0; i < nodes.length; i++) {
        var w = document.createTreeWalker(nodes[i], NodeFilter.SHOW_TEXT, null), tn;
        while ((tn = w.nextNode())) {
          if (tn.parentNode.closest && tn.parentNode.closest('.notes,mark')) continue;
          var hit = re.exec(tn.nodeValue);
          if (!hit) continue;
          var r = document.createRange(); r.setStart(tn, hit.index); r.setEnd(tn, hit.index + hit[0].length);
          var mk = el('mark', 'hl' + (t.status === 'resolved' ? ' res' : '')); r.surroundContents(mk);
          mk.title = 'Comment: ' + ((t.comments[0] && t.comments[0].author) || '');
          mk.onclick = function () { var card = view.querySelector('[data-thread="' + t.id + '"]'); if (card) { card.scrollIntoView({ block: 'center' }); card.classList.add('flash'); setTimeout(function () { card.classList.remove('flash'); }, 1200); } };
          return;
        }
      }
    });
  }

  function meta(d) {
    var m = el('div', 'dmeta');
    var l1 = el('div', 'drow');
    var s = d.status || 'draft';
    l1.appendChild(el('span', 'pill ' + (s === 'approved' ? 'p-done' : s === 'in_review' ? 'p-out' : 'p-light'), words(s)));
    var v = d.version ? 'v' + d.version : '';
    if (d.approved_version && d.version && d.version > d.approved_version) v += ' · approved v' + d.approved_version;
    if (v) l1.appendChild(el('span', 'mono muted', v));
    m.appendChild(l1);
    if (d.description) m.appendChild(el('p', 'ddesc', d.description));
    var rows = el('div', 'dkv');
    function kv(k, node) { var r = el('div', 'kvr'); r.appendChild(el('span', 'k', k)); var vv = el('span', 'v'); if (typeof node === 'string') vv.textContent = node; else vv.appendChild(node); r.appendChild(vv); rows.appendChild(r); }
    if (d.checkLine) kv('Check', d.checkLine);
    if (d.delivery && d.delivery.status) {
      var dv = el('span'), idx = STEPS.indexOf(d.delivery.status), barE = el('span', 'bar');
      STEPS.forEach(function (_, i) { barE.appendChild(el('i', i <= idx && idx > 0 ? 'on' : '')); });
      dv.appendChild(barE); dv.appendChild(document.createTextNode(' ' + words(d.delivery.status) + (d.delivery.version ? ' (v' + d.delivery.version + ')' : '')));
      if (d.delivery.by || d.delivery.at) dv.appendChild(el('span', 'muted', ' · ' + [d.delivery.by, (d.delivery.at || '').slice(0, 10)].filter(Boolean).join(', ')));
      if (d.delivery.note) dv.appendChild(el('div', 'muted', d.delivery.note));
      kv('Delivery', dv);
    }
    if (d.parent && d.parent.key) {
      var pv = el('span');
      pv.appendChild(btn('linkish', d.parent.key, function () { open(d.parent.key); }));
      if (d.parent.checked && d.parent.latest) pv.appendChild(el('span', d.parent.checked < d.parent.latest ? 'warn' : 'muted', d.parent.checked < d.parent.latest ? ' · written against v' + d.parent.checked + ', now v' + d.parent.latest : ' · v' + d.parent.latest));
      kv('Parent', pv);
    }
    if (d.prs && d.prs.length) {
      var pl = el('span');
      d.prs.forEach(function (p) {
        var r = el('div');
        r.appendChild(lnk(p.url, '#' + p.number)); r.appendChild(document.createTextNode(' ' + words(p.state) + (p.check ? ' · check ' + words(p.check) : '') + ' · '));
        r.appendChild(el('span', 'muted', p.title || ''));
        pl.appendChild(r);
      });
      kv('PRs', pl);
    }
    if (d.relations && d.relations.length) {
      var rl = el('span');
      d.relations.forEach(function (r, i) {
        if (i) rl.appendChild(document.createTextNode(', '));
        rl.appendChild(btn('linkish', r.title || r.key, function () { open(r.key); }));
        rl.appendChild(el('span', 'muted', ' (' + words(r.connection || r.type) + ')'));
      });
      kv('Related', rl);
    }
    if (d.tags && d.tags.length) kv('Tags', d.tags.join(', '));
    kv('Source', d.source === 'caliber' ? 'Caliber, latest text' + (d.fetched_at ? ' · ' + d.fetched_at : '') : 'Local file' + (d.sourceNote ? ' · ' + d.sourceNote : ''));
    m.appendChild(rows);
    return m;
  }

  function draftKey(args) { return cur ? cur.key + '|' + (args.thread_id || args.kind + ':' + (args.criterion || args.section || '')) : ''; }

  // ---- select to comment ----
  function hidePop() { if (pop) { pop.remove(); pop = null; } }
  /** The anchor for a range: its AC when inside one, else the nearest heading above it, else the whole spec. */
  function anchorOf(range) {
    var n = range.startContainer.nodeType === 1 ? range.startContainer : range.startContainer.parentNode;
    var ac = n.closest && n.closest('li.ac');
    if (ac) return { args: { kind: 'criterion', criterion: ac.getAttribute('data-ac') }, label: ac.getAttribute('data-ac') };
    var hs = [].slice.call(view.querySelectorAll('.md [data-sec]')), best = null;
    hs.forEach(function (h) { if (h === n || h.contains(n) || (h.compareDocumentPosition(n) & Node.DOCUMENT_POSITION_FOLLOWING)) best = h; });
    if (best) return { args: { kind: 'section', section: best.getAttribute('data-sec') }, label: '§ ' + best.getAttribute('data-sec') };
    return { args: { kind: 'spec' }, label: 'the whole spec' };
  }
  var selT = null;
  document.addEventListener('selectionchange', function () { clearTimeout(selT); selT = setTimeout(onSelect, 180); });
  function onSelect() {
    if (!view || sheetEl) return;
    var md = view.querySelector('.md[data-select]');
    var sel = window.getSelection();
    if (!md || !sel || sel.isCollapsed || !sel.rangeCount) { hidePop(); return; }
    var range = sel.getRangeAt(0);
    if (!md.contains(range.commonAncestorContainer) || (range.commonAncestorContainer.parentNode && range.commonAncestorContainer.parentNode.closest && range.commonAncestorContainer.parentNode.closest('.notes'))) { hidePop(); return; }
    var text = sel.toString().replace(/\s+/g, ' ').trim();
    if (text.length < 2) { hidePop(); return; }
    var a = anchorOf(range), rect = range.getBoundingClientRect(), vr = view.getBoundingClientRect();
    hidePop();
    pop = btn('selpop', 'Comment', function () { var q = text.slice(0, 600); hidePop(); compose(a.args, a.label, q); });
    pop.addEventListener('mousedown', function (e) { e.preventDefault(); });
    pop.addEventListener('touchstart', function (e) { e.stopPropagation(); }, { passive: true });
    view.appendChild(pop);
    var top = rect.bottom - vr.top + view.scrollTop + 10, left = Math.max(8, Math.min(rect.left - vr.left + rect.width / 2 - 44, vr.width - 104));
    pop.style.top = top + 'px'; pop.style.left = left + 'px';
  }

  // ---- the compose panel: new comments from a selection or for the whole spec ----
  function closeSheet() { if (sheetEl) { sheetEl.remove(); sheetEl = null; } }
  function compose(args, label, quote) {
    var d = cache[cur.key]; if (!d || !d.canComment) return;
    closeSheet();
    var k = draftKey(args) + '|' + quote.slice(0, 40);
    var box = el('div', 'csheet');
    var head = el('div', 'chead');
    head.appendChild(el('span', '', 'Comment on ' + label));
    head.appendChild(btn('dback', 'Cancel', function () { delete drafts[k]; closeSheet(); }));
    box.appendChild(head);
    if (quote) box.appendChild(el('blockquote', 'cquote', quote));
    var ta = el('textarea'); ta.rows = 4; ta.maxLength = 9000; ta.placeholder = 'Write a comment'; ta.value = drafts[k] || '';
    ta.oninput = function () { drafts[k] = ta.value; };
    box.appendChild(ta);
    var msg = el('div', 'cmsg'), row = el('div', 'crow');
    var post = btn('dbtn primary', 'Post', function () {
      var text = ta.value.trim(); if (!text) { msg.textContent = 'Write something first.'; return; }
      var body = (quote ? quote.split(/\n/).map(function (l) { return '> ' + l; }).join('\n') + '\n\n' : '') + text;
      post.disabled = true; msg.className = 'cmsg'; msg.textContent = 'Posting…';
      ask('comment', { key: cur.key, body: body, anchor: args }).then(function (r) { delete drafts[k]; closeSheet(); update(r); }, function (e) { post.disabled = false; msg.textContent = String(e); msg.className = 'cmsg bad'; });
    });
    row.appendChild(post);
    if (quote) row.appendChild(el('span', 'hint', 'Posted on ' + label + ', with the selected text quoted.'));
    box.appendChild(row); box.appendChild(msg);
    view.appendChild(box); sheetEl = box;
    ta.focus();
  }

  function threadCard(t, d, showAnchor) {
    var c = el('div', 'th' + (t.status === 'resolved' ? ' res' : '') + (t.outdated ? ' old' : ''));
    c.setAttribute('data-thread', t.id);
    var h = el('div', 'thh');
    var where = t.criterion || (t.section ? '§ ' + t.section : t.kind === 'spec' ? 'Whole spec' : '');
    if (showAnchor && where) h.appendChild(el('span', 'mono', where));
    if (t.outdated) h.appendChild(el('span', 'tag', 'outdated' + (t.origin_version ? ' · v' + t.origin_version : '')));
    if (t.status === 'resolved') h.appendChild(el('span', 'tag', 'resolved'));
    if (t.url) h.appendChild(lnk(t.url, '↗', 'dext'));
    if (h.childNodes.length) c.appendChild(h);
    var q = quoteOf(t);
    if (q) c.appendChild(el('div', 'quote', '“' + q + '”'));
    (t.comments || []).forEach(function (m, i) {
      var au = el('div', 'au');
      au.appendChild(el('b', '', m.author || 'Someone'));
      au.appendChild(document.createTextNode([m.via === 'mcp' ? ' · agent' : '', m.at ? ' · ' + m.at.slice(0, 10) : ''].join('')));
      c.appendChild(au);
      c.appendChild(el('p', 'cb2', i === 0 && !t.quote ? splitQuote(m.body).rest : m.body || ''));
    });
    if (t.status !== 'resolved' && d.canComment) {
      var acts = el('div', 'crow'), msg = el('div', 'cmsg');
      var args = { thread_id: t.id }, k = draftKey(args), replyBox = null;
      function showReply() {
        if (replyBox) return;
        replyBox = el('div', 'comp');
        var ta = el('textarea'); ta.rows = 2; ta.maxLength = 10000; ta.placeholder = 'Reply'; ta.value = drafts[k] || '';
        ta.oninput = function () { drafts[k] = ta.value; }; drafts[k] = ta.value;
        var row = el('div', 'crow');
        var send = btn('dbtn primary', 'Send', function () {
          var text = ta.value.trim(); if (!text) { msg.textContent = 'Write something first.'; return; }
          send.disabled = true; msg.textContent = 'Sending…'; msg.className = 'cmsg';
          ask('reply', { key: cur.key, thread_id: t.id, body: text }).then(function (r) { delete drafts[k]; update(r); }, function (e) { send.disabled = false; msg.textContent = String(e); msg.className = 'cmsg bad'; });
        });
        row.appendChild(send);
        row.appendChild(btn('dbtn', 'Cancel', function () { delete drafts[k]; replyBox.remove(); replyBox = null; }));
        replyBox.appendChild(ta); replyBox.appendChild(row);
        c.insertBefore(replyBox, acts);
        ta.focus();
      }
      acts.appendChild(btn('dbtn small', 'Reply', showReply));
      var res = btn('dbtn small', 'Resolve', function () {
        if (res.getAttribute('data-sure') !== '1') { res.setAttribute('data-sure', '1'); res.textContent = 'Tap again to resolve'; msg.textContent = 'Resolving closes this thread for everyone.'; msg.className = 'cmsg'; return; }
        res.disabled = true; msg.textContent = 'Resolving…';
        ask('resolve', { key: cur.key, thread_id: t.id }).then(update, function (e) { res.disabled = false; msg.textContent = String(e); msg.className = 'cmsg bad'; });
      });
      acts.appendChild(res);
      c.appendChild(acts); c.appendChild(msg);
      if (drafts[k] != null) setTimeout(showReply, 0);
    }
    return c;
  }

  /** A comment action's answer: the spec's threads as Caliber has them now. */
  function update(r) {
    var d = cache[r.key]; if (!d) return;
    d.threads = r.threads || d.threads;
    if (cur && cur.key === r.key) draw(d);
  }

  // a tap on a spec's title or a TECH/PLAN row opens it here; a tile's sheet offers its AC in the PRD
  document.addEventListener('click', function (e) {
    var a = e.target.closest && e.target.closest('[data-key]');
    if (!a || (view && view.contains(a))) return;
    if (e.target.closest('.fold')) return;
    e.preventDefault(); e.stopPropagation();
    var sh = document.getElementById('sheet'), bd = document.getElementById('bd');
    if (sh) sh.className = ''; if (bd) bd.className = '';
    open(a.getAttribute('data-key'), a.getAttribute('data-ac'));
  }, true);
}

const DOC_CSS = `
.doc{position:fixed;inset:0;z-index:10;overflow:auto;background:var(--ground);-webkit-overflow-scrolling:touch}
.dbar{position:sticky;top:0;z-index:3;display:flex;align-items:center;gap:12px;height:44px;padding:0 20px;background:var(--head);border-bottom:1px solid var(--border)}
.dback,.dbtn,.dtab,.tocitem,.linkish,.selpop{font:600 12px var(--mono);color:var(--ink);background:none;border:0;padding:0;cursor:pointer}
.dback{height:44px;color:var(--accent)}.dtitle{flex:1;min-width:0;font:12px var(--mono);color:var(--muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.dext{font:12px var(--mono);white-space:nowrap}
.dbtn{height:32px;padding:0 12px;border:1px solid var(--border);background:var(--fill)}.dbtn.small{height:28px;padding:0 8px;font-weight:500}
.dbtn.primary{background:var(--accent);border-color:var(--accent);color:var(--cell)}.dbtn:disabled{opacity:.5}
.dtabs{position:sticky;top:44px;z-index:3;display:flex;overflow-x:auto;background:var(--ground);border-bottom:1px solid var(--border);padding:0 max(4px,calc((100% - 720px)/2 - 12px))}
.dtab{height:38px;padding:0 14px;color:var(--muted);white-space:nowrap;border-bottom:2px solid transparent}.dtab.on{color:var(--ink);border-bottom-color:var(--accent)}
.dpage{max-width:720px;margin:0 auto;padding:22px 20px 96px;overflow-wrap:break-word}
.dh1{font:600 26px/1.25 var(--sans);letter-spacing:-.2px;margin:0 0 10px}
.dnote{padding:20px;color:var(--muted)}.bad{color:var(--removedT)}.warn{color:var(--amber)}.muted{color:var(--muted)}
.dmeta{padding-bottom:14px}
.drow{display:flex;flex-wrap:wrap;align-items:center;gap:10px;font-size:12px}
.ddesc{margin:10px 0 4px;color:var(--muted);font-size:15px;line-height:1.5}
.dkv{margin-top:10px;border-top:1px solid var(--divider)}.kvr{display:flex;gap:12px;padding:6px 0;font-size:13px;border-bottom:1px solid var(--divider)}
.kvr .k{flex:none;width:76px;font:600 10px var(--mono);letter-spacing:.8px;text-transform:uppercase;color:var(--muted);padding-top:3px}
.kvr .v{flex:1;min-width:0}.kvr .bar{display:inline-flex;vertical-align:middle}
.linkish{color:var(--accent);font:500 13px var(--sans)}
.toc{margin:14px 0;border:1px solid var(--divider)}.toc>summary{padding:8px 10px;cursor:pointer;font:600 11px var(--mono);letter-spacing:.8px;text-transform:uppercase;color:var(--muted)}
.toclist{display:flex;flex-direction:column;padding:0 10px 8px}.tocitem{text-align:left;font:14px var(--sans);padding:5px 0}.tocitem.l3{padding-left:14px;color:var(--muted)}.tocn{color:var(--accent);font-family:var(--mono);font-size:11px}
.disc{margin:14px 0 8px;padding:12px 14px;background:var(--fill)}
.dhd{display:flex;justify-content:space-between;align-items:center;gap:12px;font:600 11px var(--mono);letter-spacing:.8px;text-transform:uppercase;color:var(--muted)}
.disc .hint{margin:8px 0 0}.hint{font-size:12px;color:var(--muted)}
.md{font:15px/1.65 var(--sans);overflow-wrap:break-word;-webkit-user-select:text;user-select:text}
.md p{margin:0 0 12px}.md .mh{line-height:1.3;margin:30px 0 10px;scroll-margin-top:96px}
.md h2.mh{font-size:21px;padding-top:14px;border-top:1px solid var(--divider)}.md h3.mh{font-size:17px}.md h4.mh,.md h5.mh,.md h6.mh{font-size:15px}
.hcount{margin-left:8px;font:600 11px var(--mono);color:var(--accent);vertical-align:middle}
.md code{font:13px var(--mono);background:var(--fill);padding:1px 4px}
.md pre{font:12px/1.5 var(--mono);background:var(--fill);padding:12px;overflow-x:auto;white-space:pre}
.md ul,.md ol{margin:0 0 12px;padding-left:22px}.md li{margin:2px 0}.md li>p{margin:0 0 4px}
.md blockquote{margin:0 0 12px;padding:2px 0 2px 14px;border-left:3px solid var(--border);color:var(--muted)}
.md hr{border:0;border-top:1px solid var(--divider);margin:20px 0}
.tw{overflow-x:auto;margin:0 0 14px}.md table{border-collapse:collapse;font-size:13px;line-height:1.45}.md th,.md td{border-bottom:1px solid var(--divider);padding:7px 10px;text-align:left;vertical-align:top}
.md th{font:600 11px var(--mono);letter-spacing:.4px;text-transform:uppercase;color:var(--muted);border-bottom:1px solid var(--border)}
/* acceptance criteria: a hanging mono label, a hairline between them */
.md li.ac{list-style:none;margin:0 0 0 -22px;padding:8px 0 8px 12px;border-left:3px solid transparent;border-bottom:1px solid var(--divider)}
.md li.ac.v-met{border-left-color:var(--added)}.md li.ac.v-violated,.md li.ac.v-missing,.md li.ac.v-probable{border-left-color:var(--removed)}.md li.ac.v-unclear{border-left-color:var(--amber)}.md li.ac.v-elsewhere{border-left-color:var(--blue)}
.acv{display:inline-block;margin-left:8px;padding:1px 6px;font:600 10px/1.5 var(--mono);letter-spacing:.4px;text-transform:uppercase;vertical-align:1px;color:var(--cell)}
.acv.met{background:var(--added)}.acv.violated{background:var(--removed)}.acv.unclear{background:var(--amber)}.acv.elsewhere{background:var(--blue)}
.acv.missing,.acv.probable{background:none;color:var(--removedT,var(--removed));box-shadow:inset 0 0 0 1.5px var(--removed)}.acv.probable{box-shadow:none;border:1.5px dashed var(--removed)}
.md li.ac>p:first-of-type>strong:first-child{display:inline-block;font:600 11px var(--mono);letter-spacing:.3px;color:var(--muted);background:var(--fill);padding:1px 6px;margin-right:6px;vertical-align:1px}
.md li.ac.has{border-left-color:var(--accent);display:flex;flex-direction:column}.md li.ac.has>.notes{order:9}
.md li.ac.focus{border-left-color:var(--accent);background:color-mix(in srgb,var(--accent) 7%,var(--ground))}
mark.hl{background:color-mix(in srgb,var(--amber) 28%,transparent);color:inherit;cursor:pointer;border-bottom:2px solid var(--amber)}mark.hl.res{background:none;border-bottom-style:dotted}
/* threads: notes under their anchor; in the margin when the page is wide enough */
.notes{margin:4px 0 14px}
.th{margin:6px 0;padding:8px 12px;background:var(--ground);box-shadow:inset 3px 0 0 var(--accent),0 0 0 1px var(--divider);font-size:13px;line-height:1.45;transition:box-shadow .3s}
.th.res,.th.old{box-shadow:inset 3px 0 0 var(--border),0 0 0 1px var(--divider)}.th.flash{box-shadow:inset 3px 0 0 var(--accent),0 0 0 2px var(--accent)}
.thh{display:flex;gap:8px;align-items:center;font-size:11px;margin-bottom:4px}.thh .dext{margin-left:auto}
.tag{font:600 10px var(--mono);text-transform:uppercase;letter-spacing:.6px;color:var(--muted);box-shadow:inset 0 0 0 1px var(--border);padding:1px 5px}
.quote{font-style:italic;color:var(--muted);margin:0 0 4px;padding-left:8px;border-left:2px solid var(--amber)}
.th .au{font:11px var(--mono);color:var(--muted);margin-top:8px}.th .au:first-of-type{margin-top:0}.th .au b{color:var(--ink);font-weight:600}
.cb2{margin:2px 0 0;white-space:pre-wrap}
.resd>summary{cursor:pointer;font:12px var(--mono);color:var(--muted);padding:4px 0}
.comp{margin:6px 0}.comp textarea,.csheet textarea{display:block;width:100%;min-height:64px;padding:8px;font:14px/1.45 var(--sans);color:var(--ink);background:var(--cell);border:1px solid var(--border);resize:vertical}
.crow{display:flex;align-items:center;flex-wrap:wrap;gap:8px;margin-top:8px}.cmsg{font-size:12px;color:var(--muted);margin-top:4px}.cmsg:empty{display:none}
@media (min-width:1120px){
.md li.ac.has{display:list-item}
.dpage{max-width:1100px;padding-right:380px;position:relative}
.dpage>.md,.dpage>.dmeta,.dpage>.toc,.dpage>.disc,.dpage>.dh1{max-width:720px}
.md .notes{float:right;clear:right;width:330px;margin:0 -370px 10px 0;position:relative}
.md li.ac .notes{margin-right:-370px}
}
/* select to comment, and the compose panel */
.selpop{position:absolute;z-index:4;height:32px;padding:0 14px;background:var(--ink);color:var(--ground);box-shadow:0 4px 14px rgba(0,0,0,.25)}
.csheet{position:fixed;left:0;right:0;bottom:0;z-index:5;max-height:70vh;overflow:auto;padding:12px 20px 16px;background:var(--ground);border-top:1px solid var(--border);box-shadow:0 -8px 24px rgba(0,0,0,.18)}
.csheet>*{max-width:720px;margin-left:auto;margin-right:auto}
.chead{display:flex;justify-content:space-between;align-items:center;font:600 12px var(--mono);color:var(--muted)}.chead .dback{height:32px}
.cquote{margin:6px auto 8px;padding:4px 0 4px 10px;border-left:3px solid var(--amber);color:var(--muted);font-style:italic;max-height:6.5em;overflow:auto}
#sheet .open-doc{display:none}.bridge #sheet .open-doc{display:inline-block;margin-right:8px}
`;

/** The spec's family, in tab order: the PRD, its tech specs, then the plans of those (or of the PRD). */
export function familyOf(specs, key) {
  const by = (k) => specs.find((s) => s.fm.key === k);
  let root = by(key);
  for (let n = 0; root && root.fm.kind !== 'prd' && root.fm.parent && by(root.fm.parent) && n < 4; n++) root = by(root.fm.parent);
  if (!root || root.fm.kind !== 'prd') return [];
  const techs = specs.filter((s) => s.fm.kind === 'tech_spec' && s.fm.parent === root.fm.key);
  const plans = specs.filter((s) => s.fm.kind === 'plan' && (s.fm.parent === root.fm.key || techs.some((t) => t.fm.key === s.fm.parent)));
  return [root, ...techs, ...plans].map((s) => ({ key: s.fm.key, kind: s.fm.kind, title: s.fm.title || s.fm.key }));
}

const str = (x, n) => (typeof x === 'string' ? x.slice(0, n) : '');
const httpOnly = (u) => (/^https?:\/\//i.test(u ?? '') ? u : '');

/** A list_comments reply's threads, only what the viewer shows; bodies are text the page sets with textContent. */
export function threadsOf(reply) {
  return (Array.isArray(reply?.threads) ? reply.threads : []).slice(0, 200).flatMap((t) => (typeof t?.id === 'string' ? [{
    id: t.id.slice(0, 64), kind: str(t.kind, 20), status: t.status === 'resolved' ? 'resolved' : 'open', outdated: t.outdated === true,
    origin_version: Number.isInteger(t.origin_version) ? t.origin_version : null, quote: str(t.quote, 500), section: str(t.section, 300),
    criterion: /^AC-\d+$/.test(t.criterion ?? '') ? t.criterion : null, url: httpOnly(t.url),
    comments: (Array.isArray(t.comments) ? t.comments : []).slice(0, 50).map((c) => ({ author: str(c?.author, 80), via: str(c?.via, 20), at: str(c?.created_at, 25), body: str(c?.body, 10000) })),
  }] : []));
}

/** Keeps the doc's JSON under `limit` bytes (the tab's output cap is 256 KB): resolved bodies shrink first, then open ones, then the text. */
export function fitDoc(doc, limit = 240_000) {
  const size = () => Buffer.byteLength(JSON.stringify(doc));
  const cut = (threads, n) => { for (const t of threads) for (const c of t.comments) if (c.body.length > n) c.body = `${c.body.slice(0, n)}…`; };
  const res = doc.threads.filter((t) => t.status === 'resolved'), open = doc.threads.filter((t) => t.status !== 'resolved');
  for (const n of [2000, 400, 0]) { if (size() <= limit) return doc; cut(res, n); }
  for (const n of [3000, 800]) { if (size() <= limit) return doc; cut(open, n); }
  if (size() > limit) {
    const over = size() - limit;
    doc.markdown = `${doc.markdown.slice(0, Math.max(0, doc.markdown.length - over - 200))}\n\n*(The rest is too long to show here: open it in Caliber.)*`;
  }
  return doc;
}

const stripFront = (text) => String(text ?? '').replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n?/, '');

/**
 * Everything the viewer shows of one spec. With `tool` (a Caliber session) the latest text and state from read_spec and every
 * thread from list_comments; without it, or when Caliber fails, the local file and no threads (`sourceNote` says why).
 */
export async function docOf(m, key, tool, note = '', checks = false) {
  const local = m.specs.find((s) => s.fm.key === key);
  const fam = familyOf(m.specs, key);
  let d = null, threads = [], sourceNote = note;
  if (tool) {
    try {
      const [r, c, proj] = await Promise.all([tool('read_spec', { key }), tool('list_comments', { key, state: 'all' }), tool('get_project', { specs: true }).catch(() => null)]);
      const cat = projectSpecs(proj).catalog;
      if (cat.length) fam.splice(0, fam.length, ...familyOf(withCatalog(m.specs, cat), key));
      if (r && typeof r.content === 'string') d = r;
      threads = threadsOf(c);
      if (!d) sourceNote = 'Caliber did not return the text';
    } catch { sourceNote = 'Caliber unreachable'; }
  }
  if (!d && !local) throw new Error(`No spec ${key} here`);
  const fm = local?.fm ?? {};
  const prs = Array.isArray(d?.pull_requests?.pull_requests) ? d.pull_requests.pull_requests.slice(0, 20).map((p) => ({
    repo: str(p?.repo, 100), number: Number.isInteger(p?.number) ? p.number : null, title: str(p?.title, 200), state: str(p?.state, 20), check: str(p?.check, 30), url: httpOnly(p?.url),
  })).filter((p) => p.number) : [];
  const parentKey = str(d?.parent, 100) || fm.parent || '';
  const doc = {
    key, kind: str(d?.kind, 20) || fm.kind || '', title: str(d?.title, 300) || fm.title || key, description: str(d?.description, 1000) || fm.description || '',
    status: str(d?.status, 30) || fm.status || '', version: Number.isInteger(d?.version) ? d.version : Number(fm.version) || null,
    approved_version: Number.isInteger(d?.approved_version) ? d.approved_version : null,
    delivery: d?.delivery_status ? { status: str(d.delivery_status, 30), version: Number.isInteger(d.delivery_version) ? d.delivery_version : null, note: str(d.delivery_note, 600), by: str(d.delivery_by, 80), at: str(d.delivery_at, 25) } : null,
    url: httpOnly(d?.url) || httpOnly(fm.resource),
    tags: Array.isArray(d?.tags) ? d.tags.filter((t) => typeof t === 'string').slice(0, 20).map((t) => t.slice(0, 40)) : [],
    parent: parentKey ? { key: parentKey, checked: d?.parent_versions?.checked_version ?? null, latest: d?.parent_versions?.latest_version ?? null } : null,
    relations: Array.isArray(d?.relations) ? d.relations.filter((r) => typeof r?.key === 'string').slice(0, 20).map((r) => ({ key: r.key.slice(0, 100), title: str(r.title, 200), connection: str(r.connection, 30), type: str(r.type, 30) })) : [],
    prs, family: fam, source: d ? 'caliber' : 'local', sourceNote, fetched_at: d ? `${new Date().toISOString().slice(0, 16)}Z` : '',
    markdown: stripFront(d ? d.content : local.body).slice(0, 400_000), threads,
    canComment: !!tool && !sourceNote,
  };
  if (tool && checks && doc.kind === 'prd') Object.assign(doc, await docVerdicts(m, key, doc.markdown, tool));
  if (!tool) doc.commentNote = note === 'perms' ? 'The Caliber token file is readable by others, so it is not used. Run chmod 600 on it.' : 'Add a Caliber token in Settings > Plugins > Caliber to see and leave comments.';
  else if (sourceNote) doc.commentNote = 'Comments need Caliber, which did not answer. Try again later.';
  return fitDoc(doc);
}

/**
 * For the reading view of a PRD the page shows no tiles for: each AC's verdict and the check line, worked out like the rows'
 * (its deliverable PRs' checks, acVerdict). Additive: any failure leaves the document without them.
 */
export async function docVerdicts(m, key, markdown, tool) {
  try {
    const status = { deliverables: await deliverableChecks(tool, [key]) };
    const fam = familyOf(m.specs, key).map((f) => f.key).filter((k) => k !== key);
    const conf = conformanceFor({ fm: { key } }, status, null, false, fam);
    const acs = criteria(markdown);
    const cov = status.deliverables[key]?.criteria;
    const checkLine = [cov?.of && `Caliber: ${cov.met} of ${cov.of} met${cov.not_met ? ` · ${cov.not_met} not met` : ''}${cov.unclaimed ? ` · ${cov.unclaimed} unclaimed` : ''}`,
      conf && conf.list.length > 1 && `over ${conf.list.length} checks`].filter(Boolean).join(' · ');
    if (!conf?.c.usable) return checkLine ? { checkLine } : {};
    return { checkLine, verdicts: Object.fromEntries(acs.map(([n]) => [n, acVerdict(n, conf.list, acs.length).v]).filter(([, v]) => v !== 'unchecked')) };
  } catch { return {}; }
}

/** The page's requests (`act`): doc, comment, reply, resolve. Arguments are checked here; the write tools are sent only here. */
export async function act(m, name, args, connectTo) {
  const key = typeof args?.key === 'string' && /^[\w.-]{1,100}$/.test(args.key) ? args.key : null;
  if (!key) throw new CaliberSaid('No spec given');
  if (!m.slug) throw new CaliberSaid('No Caliber project slug found for this repo');
  if (name === 'doc') {
    let tool = null, note = '';
    try { tool = await connectTo(false); } catch (e) { note = e instanceof NoToken ? e.note : 'Caliber unreachable'; }
    return docOf(m, key, tool, tool ? '' : note, args.checks === true);
  }
  const body = typeof args.body === 'string' ? args.body.trim() : '';
  const thread = typeof args.thread_id === 'string' && /^[\w-]{1,64}$/.test(args.thread_id) ? args.thread_id : null;
  let call;
  if (name === 'comment') {
    const a = args.anchor ?? {};
    const anchor = a.kind === 'criterion' && /^AC-\d+$/.test(a.criterion ?? '') ? { kind: 'criterion', criterion: a.criterion }
      : a.kind === 'section' && typeof a.section === 'string' && a.section.trim() ? { kind: 'section', section: a.section.trim().slice(0, 300) } : { kind: 'spec' };
    if (!body || body.length > 10000) throw new CaliberSaid('A comment needs text, at most 10 000 characters');
    call = ['add_comment', { key, body, anchor }];
  } else if (name === 'reply') {
    if (!thread) throw new CaliberSaid('No thread given');
    if (!body || body.length > 10000) throw new CaliberSaid('A reply needs text, at most 10 000 characters');
    call = ['reply_comment', { thread_id: thread, body }];
  } else if (name === 'resolve') {
    if (!thread) throw new CaliberSaid('No thread given');
    // the person tapped Resolve twice on this thread in the page: that is their confirmation
    call = ['resolve_comment', { thread_id: thread, user_confirmed: true }];
  } else throw new CaliberSaid(`Unknown request ${name}`);
  const tool = await connectTo(true);
  await tool(...call);
  return { key, threads: threadsOf(await tool('list_comments', { key, state: 'all' })) };
}

/** No usable token: why, for the page. */
class NoToken extends Error { constructor(note) { super(note); this.note = note; } }

// ---- the model: what every view shows, one object per PRD (docs/caliber/plan.md) ------------------------------------

const MODEL_BUDGET = 7_000; // ms for every Caliber call; node start, local git and drawing the page fit in the rest of the app's 10 s
const MODEL_PR_CHECKS = 60; // get_check_status calls per page at most (multipluscard has 40 PRs)
const MODEL_IN_FLIGHT = 14; // calls to Caliber at once: a 57-call burst made some fail
const CAP = { links: 6, relations: 8, prs: 8, branches: 4, threads: 5 };
const ERR_LABEL = {
  connect: 'Caliber unreachable', get_project: 'project list unavailable', read_spec: 'spec text unavailable',
  get_deliverable: 'delivery, PRs and totals unavailable', list_comments: 'comments unavailable',
  get_check_status: 'a PR check unavailable', own_check: "this branch's check unavailable",
};
/** What a real answer of each read tool has; a reply without it (an error object, say) counts as a failed call. */
const SHAPE = {
  get_project: (r) => Array.isArray(r.specs),
  read_spec: (r) => typeof r.key === 'string',
  get_deliverable: (r) => typeof r.key === 'string',
  list_comments: (r) => Array.isArray(r.threads),
  get_check_status: (r) => !!(r.change || r.checks),
};
const prId = (p) => `${p.repo}#${p.number}`;
const httpUrl = (u) => (typeof u === 'string' && /^https?:\/\//i.test(u) ? u : null);
const int = (x) => (Number.isInteger(x) ? x : null);
const capped = (list, n) => ({ items: list.slice(0, n), more: Math.max(0, list.length - n) });

/** A get_deliverable reply's PRs (every track), each {repo, number, title, url, state, merged_at, check, blocking, spec}. */
export function deliverablePrs(d) {
  return (Array.isArray(d?.tracks) ? d.tracks : []).flatMap((t) => (Array.isArray(t?.prs) ? t.prs : []))
    .filter((p) => Number.isInteger(p?.number) && typeof p?.repo === 'string')
    .map((p) => ({ repo: p.repo, number: p.number, title: str(p.title, 300), url: httpUrl(p.url) ?? prUrl(p.repo, p.number), state: str(p.state, 30),
      merged_at: str(p.merged_at, 40), check: str(p.check, 40), blocking: int(p.blocking) ?? 0, spec: str(p.spec, 100) }));
}
/** Open PRs first, then the newest merged. */
const prOrder = (a, b) => (b.state === 'open') - (a.state === 'open') || String(b.merged_at).localeCompare(String(a.merged_at));

/**
 * Every read the model needs, within `budget` ms: get_project; then per PRD read_spec, get_deliverable and list_comments
 * together, and as soon as a PRD's deliverable answers, get_check_status for its PRs (open first, then newest merged; a PR
 * shared by two PRDs is asked once; MODEL_PR_CHECKS at most); the page's own branch alongside. Each call has its own try and
 * deadline: a failure is {call, key} in `errors` and its field stays null, and nothing here throws. `pick(catalog)` → the
 * PRD keys to read (those Caliber lists on the project page, the matched one on a rig's). The own branch is asked by name
 * (head_branch, base_branch) and never with head_sha, which would make Caliber create a check.
 */
export async function fetchProject({ slug, pick, own = null }, post, { budget = MODEL_BUDGET } = {}) {
  const t0 = Date.now();
  const out = { project: null, specs: {}, deliverables: {}, comments: {}, checks: {}, own: null, errors: [], leftOut: 0, fetchedAt: `${new Date(t0).toISOString().slice(0, 16)}Z` };
  let tool;
  let ct;
  try {
    tool = await Promise.race([connect(post, slug), new Promise((_, no) => { ct = setTimeout(() => no(new Error('late')), budget); })]);
  } catch { out.errors.push({ call: 'connect' }); return out; } finally { clearTimeout(ct); }
  // at most MODEL_IN_FLIGHT calls at once (Caliber drops some of a larger burst), and one retry for a call that fails in the
  // first half of the budget; `why` is our own word for the failure, never the server's text
  let busy = 0;
  const waiting = [];
  // the queue serves the totals and the AC text first, then the PR checks, then the comments: the budget cuts the last
  const rankOf = (name) => (name === 'get_deliverable' || name === 'read_spec' || name === 'get_project' ? 0 : name === 'get_check_status' ? 1 : 2);
  const slot = (rank) => (busy < MODEL_IN_FLIGHT ? (busy++, Promise.resolve()) : new Promise((go) => waiting.push({ go, rank })));
  const free = () => {
    if (!waiting.length) { busy--; return; }
    const i = waiting.reduce((b, w, j) => (w.rank < waiting[b].rank ? j : b), 0);
    waiting.splice(i, 1)[0].go();
  };
  const once = async (name, args) => {
    await slot(rankOf(name));
    try {
      const r = await tool(name, args);
      if (!r || typeof r !== 'object' || !(SHAPE[name] ?? (() => true))(r)) throw new Error('empty'); // an error object is not an answer
      return r;
    } finally { free(); }
  };
  const call = async (name, args, key, label = name) => {
    let timer;
    const late = new Promise((_, no) => { timer = setTimeout(() => no(new Error('late')), Math.max(0, budget - (Date.now() - t0))); });
    try {
      return await Promise.race([once(name, args).catch((e) => (Date.now() - t0 < budget / 2 ? once(name, args) : Promise.reject(e))), late]);
    } catch (e) {
      const why = ['late', 'empty', 'http'].includes(e?.message) ? e.message : 'error';
      if (name !== 'get_check_status' || label === 'own_check') out.errors.push({ call: label, ...(key ? { key } : {}), why });
      return null;
    } finally { clearTimeout(timer); }
  };
  out.project = await call('get_project', { specs: true });
  let keys = [];
  try { keys = [...new Set(pick(projectSpecs(out.project).catalog) ?? [])].filter((k) => /^[\w.-]{1,100}$/.test(k)); } catch { keys = []; }
  const seen = new Set();
  const checksOf = (d) => Promise.all(deliverablePrs(d).sort(prOrder).map((p) => {
    if (seen.has(prId(p))) return null;
    seen.add(prId(p));
    if (seen.size > MODEL_PR_CHECKS) return null;
    return call('get_check_status', { pr_number: p.number, repo: p.repo }, prId(p)).then((r) => { if (r) out.checks[prId(p)] = r; });
  }));
  await Promise.all([
    own?.branch ? call('get_check_status', { head_branch: own.branch, base_branch: own.base || 'main' }, own.branch, 'own_check').then((r) => { out.own = r; }) : null,
    ...keys.flatMap((k) => [
      call('get_deliverable', { key: k }, k).then((r) => { out.deliverables[k] = r; return checksOf(r); }),
      call('read_spec', { key: k }, k).then((r) => { out.specs[k] = r; }),
      call('list_comments', { key: k, state: 'all' }, k).then((r) => { out.comments[k] = r; }),
    ]),
  ]);
  out.leftOut = seen.size - Object.keys(out.checks).length; // over the cap, late or failed: the page says how many
  out.ms = Date.now() - t0;
  return out;
}

const DELIVERY_TONE = { in_progress: 'warn', implemented: 'ok', deployed: 'ok', verified: 'ok' };
/** A check's tone from Caliber's display key or the deliverable's check word. */
const checkTone = (k) => (['passed', 'signed_off'].includes(k) ? 'ok' : ['blocked', 'failed'].includes(k) ? 'bad' : ['pending', 'checking', 'not_checked'].includes(k) ? 'warn' : 'none');
const AC_CHAR = { met: 'm', violated: 'v', missing: 'x', unclear: 'u', elsewhere: 'e', unchecked: '-' };
const sentence = (s) => s.replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase());

/** One thread for the list: who, where, the latest words (≤ 280 characters, set as text by the view). */
function threadItem(t) {
  const cs = Array.isArray(t?.comments) ? t.comments : [];
  const last = cs[cs.length - 1];
  const ac = Number.isInteger(t?.criterion) ? `AC-${t.criterion}` : /^AC-\d+$/.test(t?.criterion ?? '') ? t.criterion : null;
  return { id: str(t?.id, 100), url: httpUrl(t?.url), anchor: ac ? { ac } : { section: str(t?.section, 200) || str(t?.location_hint, 200) || null },
    outdated: t?.outdated === true, open: t?.status === 'open', count: cs.length,
    last: last ? { author: str(last.author, 100), at: str(last.created_at, 40), text: str(last.body, 280) } : null };
}

/**
 * The page's data, pure: fetchProject's reply (`raw`, null without a token) and the repo's own state. `m` is load()'s
 * result, `work` workOf()'s branches per PRD key, `own` the page's own branch {name, sha, path, rigs} on a rig or agent
 * page. → { models: [one per PRD, in display order], ctx, pinCandidates }.
 * Numbers come only from get_deliverable.criteria. Per AC: acVerdict over the checks (own branch first, then the PRD's
 * PRs: with verdicts first, open first, newest first) on Caliber's latest AC list (the local file only when Caliber's
 * text is missing).
 */
export function buildPage({ raw = null, m, screen = 'project', work = {}, own = null, now = Math.floor(Date.now() / 1000), note = '' }) {
  const { catalog } = projectSpecs(raw?.project);
  const cat = new Map(catalog.map((c) => [c.key, c]));
  const local = new Map(m.specs.map((s) => [s.fm.key, s]));
  const focus = focused(screen) ? m.match?.prd?.fm.key ?? null : null;
  const allPrds = [...new Set([...catalog.filter((c) => c.kind === 'prd').map((c) => c.key), ...m.prds.map((p) => p.fm.key)])];
  const keys = focused(screen) ? (focus ? [focus] : []) : allPrds;
  const titleOf = (k) => str(raw?.specs?.[k]?.title, 300) || cat.get(k)?.title || local.get(k)?.fm.title || k;
  const ownConf = conformanceOf(raw?.own) ? { ...conformanceOf(raw.own), src: 'this branch' } : null;
  const ownHead = typeof raw?.own?.change?.head_sha === 'string' ? raw.own.change.head_sha : '';

  const model = (key) => {
    const s = raw?.specs?.[key] ?? null;
    const d = raw?.deliverables?.[key] ?? null;
    const c = raw?.comments?.[key] ?? null;
    const lf = local.get(key)?.fm ?? {};
    const family = new Set([key, ...(Array.isArray(d?.specs) ? d.specs.map((x) => x?.key).filter((x) => typeof x === 'string') : [])]);
    // tech specs and plans: the deliverable's list, else the catalog's and the repo's by key and parent
    const kids = d?.specs ? [...family].filter((k) => k !== key)
      : [...new Set([...catalog.map((x) => x.key), ...local.keys()])].filter((k) => k !== key && (k.startsWith(`${key}-`) || local.get(k)?.fm.parent === key));
    const specs = kids.map((k) => {
      const x = cat.get(k); const lx = local.get(k)?.fm ?? {};
      return { key: k, kind: x?.kind || lx.kind || '', title: x?.title || lx.title || k, status: x?.status || lx.status || null, version: x?.version ?? (int(Number(lx.version)) || null), url: httpUrl(x?.resource) ?? httpUrl(lx.resource) };
    });
    const delivery = typeof s?.delivery_status === 'string'
      ? { status: s.delivery_status, version: int(s.delivery_version), note: str(s.delivery_note, 300), by: str(s.delivery_by, 100), at: str(s.delivery_at, 40), tone: DELIVERY_TONE[s.delivery_status] ?? 'none' }
      : null;
    const stage = d ? { label: str(d.status, 40), next_action: str(d.next_action?.text, 300) || null,
      tone: d.stages?.checks?.blocked > 0 ? 'bad' : Array.isArray(d.attention) && d.attention.length ? 'warn' : 'none' } : null;
    const links = (Array.isArray(s?.links) ? s.links : []).map((l) => ({ title: str(l?.label ?? l?.title, 200) || 'Link', url: httpUrl(l?.url), kind: str(l?.kind, 30) }));
    const relations = (Array.isArray(s?.relations) ? s.relations : []).filter((r) => typeof r?.key === 'string' && r.connection !== 'child')
      .map((r) => ({ key: r.key, title: str(r.title, 300) || r.key, connection: str(r.connection, 30), note: str(r.note, 400) || null }));
    const prList = deliverablePrs(d).sort(prOrder).map((p) => {
      const disp = raw?.checks?.[prId(p)]?.change?.display;
      const k = typeof disp?.key === 'string' ? disp.key : p.check;
      return { repo: p.repo, number: p.number, title: p.title, url: p.url, state: p.state, merged_at: p.merged_at || null, spec: p.spec,
        check: { label: str(disp?.label, 100) || (p.check ? sentence(p.check) : 'No check'), tone: checkTone(k), blocking: p.blocking } };
    });
    const brs = (own && key === focus ? [own] : work[key] ?? []).map((b) => ({ name: b.name, sha: b.sha, worktree: b.path ? basename(b.path) : null,
      rigs: (b.rigs ?? []).map((r) => r.rig), running: (b.rigs ?? []).some((r) => r.running) }));
    const threads = (Array.isArray(c?.threads) ? c.threads : []).map(threadItem)
      .sort((a, b) => b.open - a.open || String(b.last?.at ?? '').localeCompare(String(a.last?.at ?? '')));
    const cr = d?.criteria && typeof d.criteria === 'object' ? d.criteria : null;
    const totals = cr ? { met: int(cr.met) ?? 0, of: int(cr.of) ?? 0, not_met: int(cr.not_met) ?? 0, unclaimed: int(cr.unclaimed) ?? 0 } : null;

    // the AC list: Caliber's latest text, else the repo's file
    const textSource = typeof s?.content === 'string' ? 'caliber' : 'local';
    const body = textSource === 'caliber' ? stripFront(s.content) : local.get(key)?.body ?? '';
    const list = criteria(body);
    const det = acDetails(body);
    const acIds = list.map((a) => a[0]);
    const acSections = [];
    acIds.forEach((id, i) => { const sec = det[id]?.sec ?? ''; if (!acSections.length || acSections[acSections.length - 1].label !== sec) acSections.push({ label: sec, from: i }); });

    // the checks, first first: this branch's (rig/agent page), then the PR checks that count toward this PRD
    const mine = (x) => x && (family.has(x.spec_key) || family.has(x.set_key));
    const prConfs = prList.map((p) => ({ p, x: conformanceOf(raw?.checks?.[prId(p)]) })).filter(({ x }) => mine(x))
      .filter(({ p }) => !(ownConf && raw.own.change?.pr_number === p.number))
      .sort((a, b) => (b.x.usable - a.x.usable) || prOrder(a.p, b.p))
      .map(({ p, x }) => ({ ...x, src: `PR #${p.number}` }));
    const checks = [...(key === focus && ownConf && (mine(ownConf) || !ownConf.spec_key) ? [ownConf] : []), ...prConfs];
    const verdicts = acIds.map((id) => acVerdict(id, checks, acIds.length));
    const acStrip = verdicts.map((v) => AC_CHAR[v.v] ?? '-').join('');
    const tilesMet = verdicts.filter((v) => v.v === 'met').length;
    const acsNote = !totals ? null
      : checks.some((x) => x.usable) && tilesMet !== totals.met ? `Checks mark ${tilesMet} met; Caliber counts ${totals.met}.`
        : acIds.length && acIds.length !== totals.of ? `Caliber counts ${totals.of} ACs with the tech spec; this PRD lists ${acIds.length}` : null;
    const acs = key === focus ? list.map(([id, t, sub], i) => ({ id, text: [t, ...sub].join('\n'), status: verdicts[i].v, source: verdicts[i].c?.src ?? null, note: verdicts[i].note || null })) : null;

    const errors = [];
    for (const e of raw?.errors ?? []) if (e.key === key || (e.call === 'own_check' && key === focus)) if (!errors.some((x) => x.call === e.call)) errors.push({ call: e.call, label: ERR_LABEL[e.call] ?? 'something unavailable' });
    const status = str(s?.status, 30) || cat.get(key)?.status || lf.status || null;
    return {
      key, title: titleOf(key), status, version: int(s?.version) ?? cat.get(key)?.version ?? (int(Number(lf.version)) || null),
      url: httpUrl(s?.url) ?? httpUrl(cat.get(key)?.resource) ?? httpUrl(lf.resource),
      group: delivery?.status ?? 'not_started',
      delivery, stage, specs, links: capped(links, CAP.links), relations: capped(relations, CAP.relations), prs: capped(prList, CAP.prs),
      branches: capped(brs, CAP.branches),
      threads: { open: threads.filter((t) => t.open).length, total: threads.length, ...capped(threads, CAP.threads) },
      totals, acStrip, acIds, acSections, acs, acsNote, textSource, errors,
      ...(key === focus && ownHead && own?.sha ? { ownCheckCurrent: sameCommit(ownHead, own.sha) } : {}),
    };
  };

  // board order: delivery step, then a running rig, then an open PR, then the title
  const step = (g) => { const i = STEPS.indexOf(g); return i < 0 ? STEPS.length : i; };
  const weight = (x) => (x.branches.items.some((b) => b.running) ? 2 : 0) + (x.prs.items.some((p) => p.state === 'open') ? 1 : 0);
  const models = keys.map(model).sort((a, b) => step(a.group) - step(b.group) || weight(b) - weight(a) || a.title.localeCompare(b.title));
  const pinCandidates = focused(screen) ? allPrds.filter((k) => k !== focus).map((k) => ({ key: k, title: titleOf(k) })).sort((a, b) => a.title.localeCompare(b.title)) : [];
  const repo = Array.isArray(raw?.project?.project?.repositories) ? str(raw.project.project.repositories[0]?.key, 200) : '';
  const ctx = {
    slug: m.slug, repo, now, screen, projectName: str(raw?.project?.project?.name, 200) || m.slug || '',
    leftOut: raw?.leftOut ?? 0, fetchedAt: raw?.fetchedAt ?? null,
    note: note || (raw && raw.errors.some((e) => e.call === 'connect') ? 'unreachable' : ''),
    errors: (raw?.errors ?? []).filter((e) => !e.key && e.call !== 'own_check').map((e) => ({ call: e.call, label: ERR_LABEL[e.call] ?? 'something unavailable' })),
    match: focused(screen) ? { key: focus, pinned: !!m.match?.pinned, fuzzy: !!m.match?.fuzzy, hits: m.match?.hits ?? [] } : null,
  };
  return { models, ctx, pinCandidates };
}

// ---- the view: HTML from buildPage's models only (no colour logic, no Caliber calls) ----------------------------------

const AC_TILE = { met: 'm', violated: 'v', missing: 'x', unclear: 'u', elsewhere: 'e', unchecked: '-' };
const TILE = { m: 'met', v: 'violated', x: 'missing', u: 'unclear', e: 'elsewhere', '-': 'none' };
const TILE_NAME = { met: 'Met', violated: 'Violated', missing: 'Missing (not built)', unclear: 'Unclear', elsewhere: 'In another PR', none: 'No verdict' };
const TONE = { ok: 'p-done', warn: 'p-warn', bad: 'p-bad', none: 'p-light' };
const pillOf = (text, tone) => (text ? `<span class="pill ${TONE[tone] ?? 'p-light'}">${esc(text)}</span>` : '');
const spaced = (s) => String(s ?? '').replace(/_/g, ' ');

/** One square per AC, the tile colours (collapsed card). */
const vStrip = (m) => (m.acStrip ? `<span class="mini" data-k="${esc(m.key)}" aria-hidden="true"></span>` : '');

/** "44 of 77 met · 4 not met": Caliber's numbers, the only ones on the page. */
const vTotalsLine = (m) => {
  const t = m.totals;
  if (!t || t.of == null) return '<span class="none">No Caliber count yet</span>';
  return `<b>${t.met ?? 0}</b> of ${t.of} met${t.not_met ? ` · <span class="bad">${t.not_met} not met</span>` : ''}${t.unclaimed ? ` · ${t.unclaimed} unclaimed` : ''}`;
};

/** The AC tiles of an open card: an empty grid, filled by the page script from the AC data (see AC_SCRIPT), so the HTML stays small. */
const vTilesOf = (m) => (m.acIds?.length ? `<div class="grid" data-k="${esc(m.key)}"></div>` : '');

const vPrChip = (p) => {
  const t = `#${p.number} ${p.state === 'merged' ? 'merged' : p.state === 'closed' ? 'closed' : 'open'}`;
  return `<span class="chip">${link(p.url, t) || esc(t)}${p.check?.label ? ` <span class="${p.check.tone === 'bad' ? 'bad' : p.check.tone === 'warn' ? 'amb' : ''}">${esc(p.check.label)}</span>` : ''}</span>`;
};

/** The chips under a collapsed card: what is related and where the work is, at a glance. */
const vChips = (m) => {
  const c = [];
  for (const k of ['tech_spec', 'plan']) {
    const s = (m.specs ?? []).find((x) => x.kind === k);
    if (s) c.push(`<span class="chip kind">${k === 'plan' ? 'Plan' : 'Tech'}</span>`);
  }
  for (const l of (m.links?.items ?? []).slice(0, 2)) c.push(`<span class="chip">${link(l.url, l.kind || l.title) || esc(l.kind || l.title)}</span>`);
  if (m.relations?.items?.length) c.push(`<span class="chip">${plural(m.relations.items.length + (m.relations.more ?? 0), 'relation')}</span>`);
  for (const p of (m.prs?.items ?? []).slice(0, 2)) c.push(vPrChip(p));
  const rigs = [...new Set((m.branches?.items ?? []).flatMap((b) => b.rigs ?? []))];
  const live = (m.branches?.items ?? []).some((b) => b.running);
  if (rigs.length) c.push(`<span class="chip rig${live ? '' : ' off'}">${esc(rigs[0])}${rigs.length > 1 ? ` +${rigs.length - 1}` : ''}</span>`);
  if (m.threads?.open) c.push(`<span class="chip cmt">${plural(m.threads.open, 'open thread')}</span>`);
  return c.length ? `<div class="chips">${c.join('')}</div>` : '';
};

const vSub = (k, body) => (body ? `<section class="blk"><h3 class="k">${k}</h3>${body}</section>` : '');
const vMore = (n) => (n ? `<div class="sub"><span class="v cap">and ${n} more in Caliber</span></div>` : '');

const vRelatedOf = (m) => {
  const rows = [];
  for (const s of (m.specs ?? []).filter((x) => x.kind !== 'prd')) {
    rows.push(`<div class="sub"><span class="v">${link(s.url, s.title || s.key) || esc(s.title || s.key)}</span><span class="r"><span class="kind">${esc(spaced(s.kind))}</span>${s.status ? pillOf(spaced(s.status), 'none') : ''}</span></div>`);
  }
  for (const r of m.relations?.items ?? []) {
    rows.push(`<div class="sub"><span class="v wrap"><b>${esc(spaced(r.connection))}</b> ${esc(r.title || r.key)}${r.note ? `<br><span class="cap">${esc(r.note)}</span>` : ''}</span></div>`);
  }
  for (const l of m.links?.items ?? []) rows.push(`<div class="sub"><span class="v">${link(l.url, l.title || l.url) || esc(l.title)}</span><span class="r">${esc(l.kind)}</span></div>`);
  return vSub('Related', rows.join('') + vMore((m.relations?.more ?? 0) + (m.links?.more ?? 0)));
};

const workOf2 = (m) => {
  const rows = [];
  for (const p of m.prs?.items ?? []) rows.push(`<div class="sub"><span class="v">${link(p.url, `#${p.number} ${p.title}`) || esc(`#${p.number} ${p.title}`)}</span><span class="r">${esc(p.state)}${p.check?.label ? ` · <span class="${p.check.tone === 'bad' ? 'bad' : p.check.tone === 'warn' ? 'amb' : ''}">${esc(p.check.label)}</span>` : ''}</span></div>`);
  for (const b of m.branches?.items ?? []) rows.push(`<div class="sub"><span class="v mono">${esc(b.name)}${b.worktree ? ' <span class="cap">worktree</span>' : ''}</span><span class="r">${(b.rigs ?? []).map((r) => `<span class="rig${b.running ? '' : ' off'}">${esc(r)}</span>`).join(' ')}</span></div>`);
  return vSub('Work', rows.join('') + vMore((m.prs?.more ?? 0) + (m.branches?.more ?? 0)));
};

const vDay = (at) => (/^\d{4}-\d\d-\d\d/.test(at ?? '') ? at.slice(0, 10) : '');
const vThreadsOf = (m) => {
  const th = m.threads;
  if (!th?.items?.length) return vSub('Threads', th && th.total === 0 ? '<div class="sub"><span class="v cap">No threads</span></div>' : '');
  const rows = th.items.map((t) => {
    const where = t.anchor?.ac ? t.anchor.ac : t.anchor?.section ? t.anchor.section : 'Spec';
    const l = t.last ?? {};
    return `<div class="th2${t.open ? '' : ' done'}"><div class="au">${esc(where)}${t.outdated ? ' (outdated)' : ''} · ${t.count > 1 ? `${t.count} comments · ` : ''}${esc(l.author)}${vDay(l.at) ? ` · ${vDay(l.at)}` : ''}${t.open ? '' : ' · resolved'}${link(t.url, ' · in Caliber')}</div><div class="tx">${esc(l.text)}</div></div>`;
  }).join('');
  return vSub(`Threads · ${th.open} open of ${th.total}`, rows + vMore(th.more));
};

const vErrorsOf = (m) => (m.errors?.length ? `<p class="cap warn">${m.errors.map((e) => esc(e.label)).join(' · ')}</p>` : '');

/** One PRD: a card that is a glance when folded and the whole picture when open. */
function cardOf(m, { open = false, pin = '' } = {}) {
  const d = m.delivery ?? {};
  const pills = [pillOf(spaced(m.status), 'none'), pillOf(spaced(d.status), d.tone), m.stage?.label && m.stage.label !== d.status ? pillOf(m.stage.label, m.stage.tone) : ''].join('');
  const nxt = m.stage?.next_action ? `<div class="cap">Next: ${esc(m.stage.next_action)}</div>` : '';
  const cols = `<div class="cols3">${vRelatedOf(m)}${workOf2(m)}${vThreadsOf(m)}</div>`;
  const acs = m.acIds?.length ? `<div class="blk"><h3 class="k">Acceptance criteria · ${m.acIds.length}</h3>${vTilesOf(m)}</div>` : '';
  return `<details class="row card"${open ? ' open' : ''} data-key="${esc(m.key)}"><summary><div class="top"><button type="button" class="fold" aria-label="Unfold"></button><span class="title">${link(m.url, m.title || m.key) || esc(m.title || m.key)}</span>${pin ? pinButton(pin) : ''}</div>
<div class="pills"><span class="mono key">${esc(m.key)}${m.version ? ` · v${esc(m.version)}` : ''}</span>${pills}</div>
<div class="acs">${vStrip(m)}<span class="tot mono">${vTotalsLine(m)}</span></div>${m.acsNote ? `<div class="cap">${esc(m.acsNote)}</div>` : ''}${vChips(m)}</summary>
<div class="more2">${nxt}${vErrorsOf(m)}${cols}${acs}</div></details>`;
}


/** The project screen: every PRD, grouped by delivery status. */
function projectView(models, ctx) {
  const by = new Map(); // the models already come in board order: groups keep it
  for (const m of models) (by.get(m.group) ?? by.set(m.group, []).get(m.group)).push(m);
  return [...by].map(([k, rows]) => {
    return `<section class="grp"><h2 class="sl"><span>${esc(spaced(k))}</span><span>${rows.length}</span></h2>${rows.map((m) => cardOf(m)).join('')}</section>`;
  }).join('');
}

/** The rig and agent screens: the matched PRD open, then every other PRD to pin. */
function rigView(model, ctx, pinCandidates = [], { pinned = false } = {}) {
  let out = model ? cardOf(model, { open: true }) : '<p class="note">No PRD matches this rig clearly. Pin one to show it here.</p>';
  if (pinCandidates.length) {
    out += `<details class="others"${model ? '' : ' open'}><summary class="sl"><span>${pinned ? 'Other PRDs' : 'Not this one? Pin a PRD'}</span><span>${pinCandidates.length}</span></summary>${pinCandidates.map((c) => `<div class="pick"><span class="title">${esc(c.title || c.key)}</span>${pinButton(c.key)}</div>`).join('')}</details>`;
  }
  return out;
}

const VIEW_CSS = `
.card>summary{display:block;list-style:none;padding:8px 20px 10px 4px;position:relative}.card>summary::-webkit-details-marker{display:none}
.top{display:flex;align-items:center;gap:12px;min-height:30px}.top .title{flex:1;min-width:0;white-space:normal;overflow-wrap:anywhere}
.card>summary>:not(.top){margin-left:40px}
.card .fold::before{content:"▶"}.card[open]>summary .fold::before{content:"▼"}
.pills{display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-top:4px}.key{font-size:12px;color:var(--muted)}
.p-warn{color:var(--amber);box-shadow:inset 0 0 0 1px var(--amber)}.p-bad{color:var(--removedT);box-shadow:inset 0 0 0 1px var(--removed)}
.acs{display:flex;flex-wrap:wrap;align-items:center;gap:6px 12px;margin-top:6px}.acs .mini{max-width:100%;padding:0}.card[open] .acs .mini{display:flex}
.tot{font-size:12px;color:var(--muted)}.tot b{color:var(--ink);font-weight:600}.none{color:var(--muted)}
.chips{display:flex;flex-wrap:wrap;gap:4px 12px;margin-top:6px;font:12px var(--mono);color:var(--muted)}.chip a{position:relative;z-index:1}
.chip.kind{font-weight:600;letter-spacing:.8px;text-transform:uppercase}.chip.cmt{color:var(--accent)}
.more2{padding:0 20px 12px 44px}
.cols3{display:grid;gap:0 24px;grid-template-columns:minmax(0,1fr)}
@container (min-width:820px){.cols3{grid-template-columns:repeat(3,minmax(0,1fr))}}
.blk{margin-top:10px}.blk .k{margin:0;padding:6px 0;font:600 11px var(--mono);letter-spacing:.8px;color:var(--muted);text-transform:uppercase}
.th2{border-left:2px solid var(--border);padding:2px 0 2px 10px;margin:6px 0}.th2.done{opacity:.6}.th2 .au{font:600 11px var(--mono);color:var(--muted);overflow-wrap:anywhere}
.th2 .tx{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;overflow-wrap:anywhere}
.kind{font-weight:600;letter-spacing:.8px;text-transform:uppercase}
.sub .v{overflow-wrap:anywhere;white-space:normal}.pick{display:flex;align-items:center;gap:12px;min-height:44px;padding:0 20px;border-bottom:1px solid var(--divider)}.pick .title{flex:1;min-width:0;white-space:normal;overflow-wrap:anywhere}
.row.card{background:var(--ground)}
.mini i.m{background:var(--added)}.mini i.v{background:var(--removed)}.mini i.e{background:var(--blue)}.mini i.x{background:none;box-shadow:inset 0 0 0 1.5px var(--removed)}.mini i.u{background:var(--amber)}
`;

/** A model tile's state word, for the sheet. */
const acState = (s) => TILE_NAME[s] ?? 'No verdict';

/**
 * The tab's HTML from buildPage's result. `branch` and `screen` come from the page's request. A page too big for the app's
 * 256 KB cut loses its AC strips first (never the numbers), see PAGE_BUDGET.
 */
export function renderModel({ models, ctx, pinCandidates = [] }, { branch = '', screen = 'project', rig = '' } = {}, shrink = 0) {
  const slug = ctx.slug;
  const links = slug ? [link(`${PORTAL}/projects/${slug}`, 'Project'), branch && link(`${PORTAL}/projects/${slug}/assure/branch/${encodeURI(branch)}`, `Branch ${branch}`)].filter(Boolean) : [];
  let out = `<div class="hd"><h1>Caliber${slug ? ` · <span class="mono">${esc(slug)}</span>` : ''}</h1><nav>${links.join('')}</nav></div>`;
  const data = {};
  if (focused(screen)) {
    const who = rig ? `rig <span class="mono">${esc(rig)}</span>` : branch ? `branch <span class="mono">${esc(branch)}</span>` : 'this rig';
    const m = models[0] ?? null;
    if (m && ctx.match?.pinned) out += `<p class="note">Pinned to ${who}. ${pinButton('')}</p>`;
    else if (m && ctx.match?.fuzzy) out += `<p class="note">Best guess for ${who}, from the specs' text (${esc((ctx.match.hits ?? []).join(', '))}). Not it? Pin the right PRD below.</p>`;
    else if (!m) out += `<p class="note">No PRD matches ${who} clearly, by name or by the specs' text. Pin one to show it here.</p>`;
    if (m && m.ownCheckCurrent === false) out += '<p class="note">This branch\'s Caliber check is for an older commit than its head.</p>';
    for (const a of m?.acs ?? []) data[`${m.key}|${a.id}`] = { n: a.id, state: acState(TILE[AC_TILE[a.status]] ?? 'none'), md: a.text, note: a.source ? `From ${a.source}` : a.note || '' };
    out += rigView(m, ctx, pinCandidates, { pinned: !!ctx.match?.pinned });
  } else out += projectView(models, ctx);
  const notes = { missing: 'Add a Caliber token in Settings &gt; Plugins &gt; Caliber', perms: 'Caliber token file is readable by others, so it is not used. Run chmod 600 on it', unreachable: 'Caliber unreachable' };
  const foot = [notes[ctx.note], ctx.fetchedAt && !ctx.note ? `Status fetched ${esc(ctx.fetchedAt)}` : '', ctx.leftOut ? `${plural(ctx.leftOut, 'PR check')} left out (time)` : '', ...(ctx.errors ?? []).map((e) => esc(e.label))].filter(Boolean);
  if (foot.length) out += `<p class="foot">${foot.join(' · ')}</p>`;
  // per PRD one char per AC (m v x u e -), the ids and the section starts: the script draws strips and tiles from it
  const acl = {};
  if (!shrink) for (const m of models) if (m.acIds?.length) acl[m.key] = { ids: m.acIds, s: m.acStrip, sec: (m.acSections ?? []).map((x) => [x.label, x.from]) };
  const json = JSON.stringify(acl).replace(/[<>&\u2028\u2029]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
  return page(`<div class="cb">${out}</div>${sheet(data, true)}<script type="application/json" id="acl">${json}</script>${AC_SCRIPT}${FOLD}${DOC_SCRIPT}`);
}

/** Draws the AC strips (every card) and tiles (a card when it opens) from #acl, with textContent only. */
const AC_SCRIPT = `<script>(function(){var L=JSON.parse(document.getElementById('acl').textContent),C={m:'met',v:'violated',x:'missing',u:'unclear',e:'elsewhere','-':'none'},N={met:'Met',violated:'Violated',missing:'Missing (not built)',unclear:'Unclear',elsewhere:'In another PR',none:'No verdict'};
function el(t,c,x){var e=document.createElement(t);if(c)e.className=c;if(x!=null)e.textContent=x;return e}
function strips(){[].forEach.call(document.querySelectorAll('.mini[data-k]'),function(m){var a=L[m.getAttribute('data-k')];if(!a)return;for(var i=0;i<a.s.length;i++){var c=a.s.charAt(i);m.appendChild(el('i',C[c]?c:'-'))}})}
function tiles(d){var g=d.querySelector('.grid[data-k]');if(!g||g.firstChild)return;var k=g.getAttribute('data-k'),a=L[k];if(!a)return;var n=0;
a.ids.forEach(function(id,i){while(n<a.sec.length&&a.sec[n][1]<=i){if(a.sec[n][1]===i&&a.sec[n][0])g.appendChild(el('span','gsec',a.sec[n][0]));n++}
var v=C[a.s.charAt(i)]||'none',b=el('button','tile '+v,String(id).replace(/^AC-/,''));b.type='button';b.setAttribute('data-id',k+'|'+id);b.title=id+' · '+N[v];g.appendChild(b)})}
strips();[].forEach.call(document.querySelectorAll('details.card[open]'),tiles);
document.addEventListener('toggle',function(e){if(e.target.open&&e.target.classList&&e.target.classList.contains('card'))tiles(e.target)},true)})();</script>`;

/** renderModel, and without the AC data when that is still over the app's cut. */
export function renderFit(built, req) {
  let out = renderModel(built, req);
  if (out.length > PAGE_BUDGET) out = renderModel(built, req, 1);
  return out;
}

// ---- the page ---------------------------------------------------------------------------------------------------

/** The rig and agent screens show the one PRD their branch and rig name match; the project screen shows them all. */
const focused = (screen) => screen === 'rig' || screen === 'agent';

/** Where a rig's pinned PRD is kept: outside the plugin folder, so no install or update (which uploads that folder) touches it. */
let PINS = join(homedir(), '.config', 'pocketrig', 'caliber-pins.json'); // the self-test points it at a temp file
/** The repo (its main checkout, the same for every worktree) and the rig, or the branch when there is no rig name. */
const pinId = (top, rig, branch) => `${git(top, 'rev-parse', '--path-format=absolute', '--git-common-dir') || top}|${rig ? `rig:${rig}` : `branch:${branch}`}`;
export function readPins(file) {
  try { const o = JSON.parse(readFileSync(file ?? PINS, 'utf8')); return o && typeof o === 'object' && !Array.isArray(o) ? o : {}; } catch { return {}; }
}
/** Pins `key` (a PRD) for this rig, or unpins with null. */
export function setPin({ dir, rig = '', branch = '', pinFile }, key) {
  pinFile ??= PINS;
  const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
  const pins = readPins(pinFile);
  const id = pinId(top, rig, branch);
  if (key) pins[id] = key; else delete pins[id];
  mkdirSync(dirname(pinFile), { recursive: true });
  writeFileSync(pinFile, `${JSON.stringify(pins, null, 2)}\n`);
}

/**
 * What the repo has locally, or null when it is not linked to Caliber. `screen` is PR_SCREEN; `rig` the rig's name. On the rig
 * and agent screens `match` is the PRD pinned for the rig, else the one matchPrd finds (by name, else a clear fuzzy guess).
 */
export function load({ dir, branch, screen = 'project', rig = '', catalog = null, bodies = null, pinFile }) {
  pinFile ??= PINS;
  const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
  const block = ['CLAUDE.md', 'AGENTS.md'].map((f) => join(top, f)).filter(existsSync)
    .map((f) => BLOCK.exec(readFileSync(f, 'utf8'))?.[1]).find(Boolean) ?? null;
  const specDir = join(top, '.caliber', 'specs');
  let specs = existsSync(specDir)
    ? readdirSync(specDir).filter((f) => f.endsWith('.md') && f !== 'index.md').sort().flatMap((f) => {
        const text = readFileSync(join(specDir, f), 'utf8');
        const fm = frontmatter(text);
        return fm ? [{ fm, body: text.replace(/^---[\s\S]*?\r?\n---\r?\n?/, '') }] : [];
      })
    : [];
  if (!block && !git(top, 'config', '--local', 'caliber.project') && !specs.length) return null;
  specs = withCatalog(specs, catalog).map((s) => (s.remote && typeof bodies?.[s.fm.key] === 'string' ? { ...s, body: stripFront(bodies[s.fm.key]) } : s));
  const prds = specs.filter((s) => s.fm.kind === 'prd');
  const techs = specs.filter((s) => s.fm.kind === 'tech_spec');
  let match = null;
  if (focused(screen)) {
    const pin = readPins(pinFile)[pinId(top, rig, branch)];
    const pinned = typeof pin === 'string' ? prds.find((p) => p.fm.key === pin) : null;
    match = pinned ? { prd: pinned, hits: [], pinned: true, tie: [] } : matchPrd(prds, techs, { rig, branch, fuzzy: true });
  }
  return { top, specs, prds, techs, slug: projectSlug(top, block, specs), match };
}

/** What to ask the server: the slug, the spec keys shown (capped), how many were left out, and the rig's branch check. */
export function wants(opts) {
  const m = load(opts);
  if (!m?.slug) return null;
  const base = git(m.top, 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD').replace(/^origin\//, '') || 'main';
  const all = Object.values(opts.screen === 'project' && opts.gathered ? workOf(opts.gathered, m.prds, m.techs) : {}).flat().sort((a, b) => b.ts - a.ts).map((b) => ({ name: b.name, sha: b.sha, base }));
  const fam = (p) => familyOf(m.specs, p.fm.key).map((f) => m.specs.find((s) => s.fm.key === f.key));
  const shown = m.match ? (m.match.prd ? fam(m.match.prd) : []) : m.prds.flatMap(fam);
  const keys = shown.map((s) => s.fm.key).filter(Boolean);
  const byKind = [...shown.filter((s) => s.fm.kind === 'prd'), ...shown.filter((s) => s.fm.kind !== 'prd')].map((s) => s.fm.key).filter(Boolean);
  const commentKeys = byKind.slice(0, MAX_COMMENTS);
  const sha = m.match ? git(m.top, 'rev-parse', 'HEAD') : ''; // the branch's own check, whichever PRD the page ends up showing
  return { slug: m.slug, keys, commentKeys, skipped: Math.max(0, byKind.length - MAX_COMMENTS), check: sha && opts.branch ? { branch: opts.branch, sha, base } : null,
    branches: all.slice(0, MAX_BRANCHES), skippedBranches: Math.max(0, all.length - MAX_BRANCHES),
    // Caliber's coverage and its PRs' checks for every PRD whose ACs a view shows: all on the project screen and in the rig's
    // list when nothing matched, the matched one on the rig and agent screens
    deliverables: (m.match ? (m.match.prd ? [m.match.prd] : m.prds) : shown).filter((s) => s.fm.kind === 'prd' && !s.remote).map((s) => s.fm.key),
    // on the rig and agent screens the page matches with Caliber's catalog too: a PRD only Caliber has (not in the repo yet)
    // can be the rig's; serverStatus asks this once it has the catalog, for that PRD's text (its ACs) and checks
    refine: m.match ? (catalog) => {
      const mc = load({ ...opts, catalog });
      const p = mc?.match?.prd;
      return p && p.fm.kind === 'prd' ? { deliverables: [p.fm.key], bodies: p.remote ? [p.fm.key] : [] } : null;
    } : null };
}

/** Most a page may be: the app cuts a tab's output at 256 KB. */
export const PAGE_BUDGET = 240_000;

/**
 * The tab's HTML. A project whose page would be over PAGE_BUDGET is drawn compact (AC text left to the PRD viewer), and
 * if that is still too big, without the AC grids.
 */
export function render(opts) {
  const full = renderAs(opts);
  if (!full || full.length <= PAGE_BUDGET || focused(opts.screen ?? 'project')) return full;
  const compact = renderAs({ ...opts, compact: true });
  if (compact.length <= PAGE_BUDGET) return compact;
  const noMini = renderAs({ ...opts, compact: true, minis: false }); // the folded rows' mini grids go before the grids do
  return noMini.length <= PAGE_BUDGET ? noMini : renderAs({ ...opts, compact: true, grids: false });
}

/** The tab's HTML, or null when not linked. `status` is serverStatus's result (plus `skipped`); `note` says why it is absent. */
export function renderAs(opts) {
  const { branch, screen = 'project', rig = '', status = null, note = '', compact = false, grids = true, minis = true } = opts;
  const m = load({ ...opts, catalog: status?.catalog, bodies: status?.bodies });
  if (!m) return null;
  const { slug, specs, prds, techs } = m;
  const techsOf = (p) => techs.filter((t) => t.fm.parent === p.fm.key);
  const plansOf = (p) => specs.filter((s) => s.fm.kind === 'plan' && (s.fm.parent === p.fm.key || techsOf(p).some((t) => t.fm.key === s.fm.parent)));
  const underPrd = (s) => prds.some((p) => (s.fm.kind === 'tech_spec' && s.fm.parent === p.fm.key) || plansOf(p).includes(s));
  const others = specs.filter((s) => s.fm.kind !== 'prd' && !underPrd(s));

  const data = {};
  const work = screen === 'project' && opts.gathered ? workOf(opts.gathered, prds, techs) : {};
  const now = opts.now;
  const links = slug ? [link(`${PORTAL}/projects/${slug}`, 'Project'), branch && link(`${PORTAL}/projects/${slug}/assure/branch/${encodeURI(branch)}`, `Branch ${branch}`)].filter(Boolean) : [];
  let out = `<div class="hd"><h1>Caliber${slug ? ` · <span class="mono">${esc(slug)}</span>` : ''}</h1><nav>${links.join('')}</nav></div>`;
  if (!slug) out += '<p class="note">Linked to Caliber, but no project slug found in the block or <span class="mono">git config caliber.project</span>.</p>';
  if (!specs.length) out += '<p class="note">No specs in <span class="mono">.caliber/specs/</span> yet. Run <span class="mono">/caliber:setup</span> or <span class="mono">update_specs</span> on the host.</p>';

  const group = (label, rows, head = '') => `<section class="grp"><h2 class="sl"><span>${esc(label)}</span><span>${rows.length}</span></h2>${head}${rows.join('')}</section>`;
  if (focused(screen)) {
    const who = rig ? `rig <span class="mono">${esc(rig)}</span>` : branch ? `branch <span class="mono">${esc(branch)}</span>` : 'this rig';
    // a picker row: title, status and Pin; no AC strip (its checks are not fetched here, so it would only look unchecked)
    const pickRow = (p) => rowOf(p, [], status, data, { flat: true, minis: false, compact: true, grids: false, pin: p.fm.key });
    if (m.match.prd) {
      const p = m.match.prd;
      if (m.match.pinned) out += `<p class="note">Pinned to ${who}. ${pinButton('')}</p>`;
      else if (m.match.fuzzy) out += `<p class="note">Best guess for ${who}, from the specs' text (${esc(m.match.hits.join(', '))}). Not it? Pin the right PRD below.</p>`;
      out += rowOf(p, techsOf(p), status, data, { expanded: true, branch, plans: plansOf(p) });
      const rest = prds.filter((x) => x !== p);
      if (rest.length) out += `<details class="others"${m.match.fuzzy ? ' open' : ''}><summary class="sl"><span>${m.match.pinned ? 'Other PRDs' : 'Not this one? Pin a PRD'}</span><span>${rest.length}</span></summary>${rest.map(pickRow).join('')}</details>`;
    } else {
      out += `<p class="note">No PRD matches ${who}${m.match.tie.length > 1 ? ' clearly' : ''}, by name or by the specs' text. Pin one to show it here.</p>`;
      // closest first (the fuzzy ranking, then name ties), then the rest; each with its Caliber status like on the project screen
      const order = [...new Set([...(m.match.ranked ?? []), ...m.match.tie, ...prds])];
      if (order.length) out += group('PRDs', order.map((p) => rowOf(p, techsOf(p), status, data, { slug, now, plans: plansOf(p), compact: true, grids: false, pin: p.fm.key })));
    }
  } else {
    const items = [...prds, ...others];
    const live = items.some((i) => status?.specs?.[i.fm.key]?.delivery);
    const colOf = (i) => (live ? (status.specs[i.fm.key]?.delivery ?? 'not_started') : (status?.specs?.[i.fm.key]?.status ?? i.fm.status) || 'draft');
    const base = live ? STEPS : ['draft', 'in_review', 'approved'];
    const cols = [...base, ...new Set(items.map(colOf).filter((c) => !base.includes(c)))];
    const rowFor = (i) => rowOf(i, i.fm.kind === 'prd' ? techsOf(i) : [], status, data, { work: work[i.fm.key], slug, now, flat: i.fm.kind !== 'prd', plans: i.fm.kind === 'prd' ? plansOf(i) : [], compact, grids, minis });
    const head = '<div class="cols"><span>PRD</span><span>Status</span><span>Delivery</span><span>Score</span><span>Work</span></div>';
    let first = true; // groups with nothing in them are left out
    out += cols.map((c) => {
      const mine = items.filter((i) => colOf(i) === c).sort((x, y) => rank(y.fm.key, work, status) - rank(x.fm.key, work, status) || String(x.fm.title || x.fm.key).localeCompare(String(y.fm.title || y.fm.key)));
      if (!mine.length) return '';
      const h = first ? head : '';
      first = false;
      return group(c.replace(/_/g, ' '), mine.map(rowFor), h);
    }).join('');
  }
  const notes = { missing: 'Add a Caliber token in Settings &gt; Plugins &gt; Caliber',
    perms: 'Caliber token file is readable by others, so it is not used. Run chmod 600 on it',
    unreachable: 'Caliber unreachable' };
  if (notes[note]) out += `<p class="foot">${notes[note]}</p>`;
  else if (status?.fetched_at) out += `<p class="foot">Status fetched ${esc(status.fetched_at)}${status.skipped ? `; comment counts for ${status.skipped} specs left out` : ''}${status.skippedBranches ? `; PR status for ${Object.keys(status.branches ?? {}).length} branches, ${status.skippedBranches} left out` : ''}</p>`;
  if (!grids) out += '<p class="foot">Too many acceptance criteria to show here: open a PRD to read them.</p>';
  return page(`<div class="cb">${out}</div>${sheet(data, compact && grids)}${FOLD}${DOC_SCRIPT}`);
}

// ---- self-test ----------------------------------------------------------------------------------------------

/** The document viewer and the page's requests: markdown, the page script, rows that open docs, doc, comment, reply, resolve. */
async function docTests(dir, has, lacks, eq) {
  const secsOf2 = (o) => [...o.matchAll(/<h2 class="sl"><span>([^<]*)<\/span><span>(\d+)<\/span>/g)].map((m) => `${m[1]}:${m[2]}`);
  // markdown → tree
  const t = mdParse('# Title\n\nSome **bold** and *it* and `co|de` [x](https://a.b/c) [y](javascript:alert(1)) https://e.x/y.\n\n## 4.1 Part\n- **AC-1** First\n  - sub one\n  - sub two\n- **AC-2** Second\n\n1. one\n2. two\n\n| A | B |\n|---|---|\n| `a|b` | c \\| d |\n\n> quoted\n\n```\n<script>x</script>\n```\n---\nsnake_case_word and 2 * 3 * 4');
  eq(t.map((b) => b.t), ['h', 'p', 'h', 'ul', 'ol', 'table', 'quote', 'code', 'hr', 'p']);
  eq(t[0], { t: 'h', n: 1, c: ['Title'], s: 'Title' });
  eq(t[1].c, ['Some ', { t: 'b', c: ['bold'] }, ' and ', { t: 'i', c: ['it'] }, ' and ', { t: 'code', x: 'co|de' }, ' ', { t: 'a', href: 'https://a.b/c', c: ['x'] }, ' ', 'y', ' ', { t: 'a', href: 'https://e.x/y', c: ['https://e.x/y'] }, '.']);
  eq(t[2].s, '4.1 Part');
  eq(t[3].items.length, 2);
  eq(t[3].items[0][0].c[0], { t: 'b', c: ['AC-1'] });
  eq(t[3].items[0][1].items.map((i) => i[0].c[0]), ['sub one', 'sub two']);
  eq(t[4].items.length, 2);
  eq(t[5].head, [['A'], ['B']]);
  eq(t[5].rows, [[[{ t: 'code', x: 'a|b' }], ['c | d']]]);
  eq(t[7], { t: 'code', x: '<script>x</script>' });
  eq(t[9].c, ['snake_case_word and 2 * 3 * 4']);
  eq(mdParse('- a\n\n- b\n\ntext')[0].items.length, 2); // a loose list stays one list
  eq(mdParse(null), []);
  const real = join(process.env.HOME ?? '', 'Documents/infinum/flutter-multi-plus-card/.caliber/specs');
  if (existsSync(real)) for (const f of readdirSync(real).filter((x) => x.endsWith('.md'))) mdParse(readFileSync(join(real, f), 'utf8')); // every real spec parses

  // the page script: parses, carries no closing tag of its own, sets text only
  const code = /<script>(var mdParse=[\s\S]*?)<\/script>/.exec(DOC_SCRIPT)[1];
  new Function(code);
  lacks(code, '</', '<!--', 'innerHTML', 'outerHTML', 'insertAdjacentHTML', 'document.write', 'eval(');

  // rows: title, tech and plan rows open the doc; a plan sits under its PRD, not in the list
  writeFileSync(join(dir, '.caliber', 'specs', 'pop-ups-plan.md'), '---\nkey: pop-ups-plan\nkind: plan\ntitle: Pop-ups plan\nstatus: draft\nparent: pop-ups-tech\n---\n# Pop-ups plan\n## Spike\n');
  let out = render({ dir, branch: 'x' });
  has(out, '<a class="t" data-key="pop-ups" href=', '<a data-key="pop-ups-tech" href=', '<span class="k">Plan</span><span class="v"><a data-key="pop-ups-plan">Pop-ups plan</a>', "el('button','open-doc','Open in PRD')", 'window.PocketRig');
  eq(out.split('Pop-ups plan').length, 2); // once, under its PRD
  eq(familyOf(load({ dir, branch: 'x' }).specs, 'pop-ups-plan').map((f) => f.key), ['pop-ups', 'pop-ups-tech', 'pop-ups-plan']);
  eq(familyOf(load({ dir, branch: 'x' }).specs, 'q4-cleanup'), []);
  eq(wants({ dir, branch: 'x' }).keys, ['catalogues', 'pop-ups', 'pop-ups-tech', 'pop-ups-plan']);

  // doc: local without a token; Caliber's latest text, state and threads with one
  const m = load({ dir, branch: 'x' });
  let d = await docOf(m, 'pop-ups', null, 'missing');
  eq([d.source, d.canComment, d.threads, d.family.length], ['local', false, [], 3]);
  has(d.markdown, '- **AC-1** A pop-up shows once per day.'); lacks(d.markdown, 'caliber: 1', 'resource:');
  has(d.commentNote, 'Add a Caliber token');
  const calls = [];
  const R = 'https://app.caliberhq.io/projects/multipluscard/define';
  const thread = (id, status, extra = {}) => ({ id, kind: 'section', status, outdated: false, origin_version: 2, quote: null, section: '4.1 Part', criterion: null, url: `${R}/pop-ups?thread=${id}`, comments: [{ author: 'Ana', via: 'portal', body: `body ${id} </script>`, created_at: '2026-11-29T10:00:00Z', reactions: [] }], ...extra });
  let threads = [thread('t1', 'open'), thread('t2', 'resolved', { kind: 'criterion', criterion: 'AC-2', url: 'javascript:x' })];
  const tool = async (name, args) => {
    calls.push([name, args]);
    if (name === 'read_spec') return { key: args.key, kind: 'prd', title: 'Pop-ups', status: 'in_review', version: 4, approved_version: 3, delivery_status: 'in_progress', delivery_note: 'PR #9', delivery_by: 'L', url: `${R}/pop-ups`, parent_versions: null, relations: [{ key: 'home', title: 'Home', connection: 'related' }], pull_requests: { pull_requests: [{ repo: 'a/b', number: 9, title: 'T', state: 'open', check: 'passed', url: 'https://github.com/a/b/pull/9' }] }, content: '---\nkey: pop-ups\n---\n# Pop-ups\nNEWER TEXT' };
    if (name === 'list_comments') return { key: args.key, threads };
    if (name === 'add_comment') { threads = [...threads, thread('t3', 'open', { section: args.anchor.section ?? null })]; return { id: 't3' }; }
    if (name === 'reply_comment') { threads[0].comments.push({ author: 'Me', via: 'mcp', body: args.body }); return {}; }
    if (name === 'resolve_comment') { threads[0].status = 'resolved'; return {}; }
    throw new Error(name);
  };
  d = await docOf(m, 'pop-ups', tool);
  eq([d.source, d.canComment, d.version, d.approved_version, d.delivery.status, d.prs[0].number, d.relations[0].key], ['caliber', true, 4, 3, 'in_progress', 9, 'home']);
  has(d.markdown, 'NEWER TEXT'); lacks(d.markdown, 'key: pop-ups');
  eq(d.threads.map((x) => [x.id, x.status, x.url]), [['t1', 'open', `${R}/pop-ups?thread=t1`], ['t2', 'resolved', '']]); // not-http links dropped
  eq(Object.keys(d.threads[0].comments[0]), ['author', 'via', 'at', 'body']); // reactions and the rest are not kept
  d = await docOf(m, 'pop-ups', async () => { throw new Error('Bearer secret'); });
  eq([d.source, d.canComment, d.sourceNote], ['local', false, 'Caliber unreachable']);
  lacks(JSON.stringify(d), 'secret');

  // fitDoc keeps a doc under the cap, resolved bodies first
  const big = { markdown: 'x'.repeat(100_000), threads: [{ status: 'resolved', comments: [{ body: 'r'.repeat(150_000) }] }, { status: 'open', comments: [{ body: 'o'.repeat(5000) }] }] };
  fitDoc(big);
  eq([big.threads[1].comments[0].body.length, big.markdown.length], [5000, 100_000]);
  eq(Buffer.byteLength(JSON.stringify(big)) <= 240_000, true);
  const huge = fitDoc({ markdown: 'y'.repeat(300_000), threads: [] });
  eq(Buffer.byteLength(JSON.stringify(huge)) <= 240_000, true); has(huge.markdown, 'open it in Caliber');

  // the page's requests: checked arguments, the comment tools only here, fresh threads back
  const mk = (comments) => { calls.push(['connect', comments]); return tool; };
  calls.length = 0;
  let r = await act(m, 'comment', { key: 'pop-ups', body: '  Why six?  ', anchor: { kind: 'section', section: '4.1 Part' } }, mk);
  eq(calls.slice(0, 2), [['connect', true], ['add_comment', { key: 'pop-ups', body: 'Why six?', anchor: { kind: 'section', section: '4.1 Part' } }]]);
  eq([r.key, r.threads.length], ['pop-ups', 3]);
  calls.length = 0;
  await act(m, 'comment', { key: 'pop-ups', body: 'x', anchor: { kind: 'criterion', criterion: 'AC-2; drop' } }, mk);
  eq(calls[1][1].anchor, { kind: 'spec' }); // a bad anchor is the whole spec, never passed through
  await act(m, 'comment', { key: 'pop-ups', body: 'x', anchor: { kind: 'criterion', criterion: 'AC-2' } }, mk);
  eq(calls.find((c) => c[0] === 'add_comment' && c[1].anchor.kind === 'criterion')[1].anchor, { kind: 'criterion', criterion: 'AC-2' });
  calls.length = 0;
  r = await act(m, 'reply', { key: 'pop-ups', thread_id: 't1', body: 'Answer' }, mk);
  eq(calls[1], ['reply_comment', { thread_id: 't1', body: 'Answer' }]);
  eq(r.threads[0].comments.at(-1).body, 'Answer');
  calls.length = 0;
  r = await act(m, 'resolve', { key: 'pop-ups', thread_id: 't1' }, mk);
  eq(calls[1], ['resolve_comment', { thread_id: 't1', user_confirmed: true }]);
  eq(r.threads[0].status, 'resolved');
  calls.length = 0;
  await act(m, 'doc', { key: 'pop-ups' }, mk);
  eq(calls[0], ['connect', false]); // reading a doc never opens the comment path
  const refused = async (name, args) => { try { await act(m, name, args, mk); } catch (e) { return e.message; } return 'not refused'; };
  eq(await refused('comment', { key: 'pop-ups', body: '   ' }), 'A comment needs text, at most 10 000 characters');
  eq(await refused('comment', { key: 'pop-ups', body: 'z'.repeat(10001) }), 'A comment needs text, at most 10 000 characters');
  eq(await refused('reply', { key: 'pop-ups', thread_id: '$(rm -rf)', body: 'x' }), 'No thread given');
  eq(await refused('resolve', { key: 'pop-ups' }), 'No thread given');
  eq(await refused('approve', { key: 'pop-ups' }), 'Unknown request approve');
  eq(await refused('doc', { key: '../etc' }), 'No spec given');
  eq(calls.filter((c) => ['approve_spec', 'save_spec'].includes(c[0])).length, 0);
  // no token: the doc is the local file, and says how to comment
  d = await act(m, 'doc', { key: 'pop-ups' }, () => { throw new NoToken('missing'); });
  eq([d.source, d.canComment], ['local', false]);

  rmSync(join(dir, '.caliber', 'specs', 'pop-ups-plan.md'));

  // AC details: its section and its own markdown; the grid's section labels, the row's mini grid, the sheet's formatted text
  const det = acDetails('# T\n## 4.1 The **catalogue**\n- **AC-1** Shows `code` and [x](https://a.b):\n  - sub one\n\n    more\n- **AC-2** Two.\n### Exits\n- **AC-3** Three.\nSee AC-1 in prose.');
  eq(det['AC-1'], { sec: '4.1 The catalogue', md: 'Shows `code` and [x](https://a.b):\n- sub one\n\n  more' });
  eq([det['AC-2'].sec, det['AC-3'].sec, det['AC-3'].md], ['4.1 The catalogue', 'Exits', 'Three.']);
  eq(Object.keys(det), ['AC-1', 'AC-2', 'AC-3']);
  writeFileSync(join(dir, '.caliber', 'specs', 'sec.md'), '---\nkey: sec\nkind: prd\ntitle: Sec\nstatus: draft\n---\n## Part A\n- **AC-1** One `x`.\n- **AC-2** Two.\n## Part B\n- **AC-3** Three.\n');
  out = render({ dir, branch: 'x' });
  has(out, '<span class="gsec">Part A</span><button type="button" class="tile none" data-id="sec|AC-1"', '<span class="gsec">Part B</span><button type="button" class="tile none" data-id="sec|AC-3"');
  has(out, '<span class="mini" aria-hidden="true"><i></i><i></i><i></i></span>', '"md":"One `x`.","sec":"Part A"');
  has(render({ dir, branch: 'x', screen: 'rig', rig: 'sec' }), 'class="row" open', 'data-id="sec|AC-1"'); lacks(render({ dir, branch: 'x', screen: 'rig', rig: 'sec' }), 'class="mini"'); // open row: the full grid, no mini
  rmSync(join(dir, '.caliber', 'specs', 'sec.md'));
  has(DOC_SCRIPT, 'var mdDom=function mdDom(');

  // statuses from get_project for every spec, and the specs only Caliber has get rows
  const proj = { spec_url: `${R}/{key}`, specs: [
    { key: 'pop-ups', kind: 'prd', title: 'Pop-ups', status: 'approved', version: 4, approved_version: 4, delivery_status: 'implemented' },
    { key: 'catalogues', kind: 'prd', title: 'Catalogues', status: 'in_review', version: 6, approved_version: 5 },
    { key: 'impersonation', kind: 'prd', title: 'Impersonation', status: 'in_review', version: 9 },
    { key: 'impersonation-tech', kind: 'tech_spec', title: 'Impersonation tech', status: 'approved', version: 6, delivery_status: 'implemented' },
    { key: 'bad key"><x', kind: 'prd' }] };
  const ps = projectSpecs(proj);
  eq(ps.specs['pop-ups'], { status: 'approved', delivery: 'implemented', version: 4, approved_version: 4, url: `${R}/pop-ups` });
  eq(ps.catalog.map((c) => c.key), ['pop-ups', 'catalogues', 'impersonation', 'impersonation-tech']);
  eq(projectSpecs({ spec_url: 'javascript:{key}', specs: [{ key: 'a' }] }).specs.a.url, undefined);
  const merged = withCatalog(load({ dir, branch: 'x' }).specs, ps.catalog);
  eq(merged.filter((x) => x.remote).map((x) => [x.fm.key, x.fm.parent]), [['impersonation', ''], ['impersonation-tech', 'impersonation']]);
  out = render({ dir, branch: 'x', status: { specs: ps.specs, catalog: ps.catalog } });
  eq(secsOf2(out), ['not started:3', 'implemented:1']); // delivery for every spec: catalogues has none, so not started; brief too
  has(out, '>Impersonation<', 'not in the repo yet', '<span class="k">Tech</span><span class="v"><a data-key="impersonation-tech"');
  has(out, 'catalogues v6, approved v5');
  const sp = await serverStatus({ slug: 'multipluscard', keys: ['pop-ups', 'pop-ups-tech'], commentKeys: [] }, async (body) => {
    const reply = (result) => ({ status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result }) });
    if (body.params?.name === 'get_project') return reply({ structuredContent: proj });
    if (body.params?.name === 'read_spec') return reply({ structuredContent: { status: 'draft', url: `${R}/pop-ups-tech` } });
    return reply({ structuredContent: {} });
  });
  eq([sp.specs['pop-ups'].status, sp.specs['pop-ups-tech'].status, sp.catalog.length], ['approved', 'draft', 4]); // read_spec only for what get_project lacked

  // a big project stays under the tab's cap: compact first (no AC text in the page), then without grids
  const bigDir = join(dir, 'big');
  mkdirSync(join(bigDir, '.caliber', 'specs'), { recursive: true });
  writeFileSync(join(bigDir, 'CLAUDE.md'), readFileSync(join(dir, 'CLAUDE.md')));
  const many = (prds, acs) => { for (let i = 0; i < prds; i++) writeFileSync(join(bigDir, '.caliber', 'specs', `p${i}.md`), `---\nkey: p${i}\nkind: prd\ntitle: P${i}\nstatus: approved\n---\n${Array.from({ length: acs }, (_, n) => `- **AC-${n + 1}** ${'long criterion text '.repeat(12)}`).join('\n')}\n`); };
  many(20, 80);
  out = render({ dir: bigDir, branch: 'x' });
  eq(out.length <= PAGE_BUDGET, true);
  has(out, 'class="tile none" data-id="p3|AC-80">80<', 'id="sheet"', "state:t&&t.title?(t.title.split(' · ')[1]||''):(TS[t?t.className.split(' ')[1]:'']||'Not checked')"); // a bare tile: no title or type
  lacks(out, 'long criterion text', 'Too many acceptance criteria');
  new Function(/<script>\n\(function\(\)\{var D=([\s\S]*?)<\/script>/.exec(out)[0].slice(8, -9)); // the sheet script still parses
  many(60, 120);
  out = render({ dir: bigDir, branch: 'x' });
  eq(out.length <= PAGE_BUDGET, true);
  has(out, 'Too many acceptance criteria to show here'); lacks(out, 'class="tile');
  eq(render({ dir, branch: 'x' }).includes('long criterion'), false);
  has(render({ dir, branch: 'x' }), 'It can be &lt;dismissed&gt;'); // a small project keeps the full page
}

/** The view: hostile server and file values stay text, links are https only, the AC data is script-safe, the page has no token. */
function viewTests(eq, has, lacks) {
  const bad = '<img src=x onerror=alert(1)>';
  const evil = '</script><script>alert(2)</script><!--';
  const mk = (key, o = {}) => ({ key, title: bad, status: 'approved', version: 2, url: 'javascript:alert(3)', group: 'in_progress', delivery: { status: 'in_progress', tone: 'ok' }, stage: { label: bad, tone: 'warn', next_action: bad },
    specs: [{ key: 't', kind: 'tech_spec', title: bad, status: 'approved', url: 'data:text/html,x' }], links: { items: [{ title: bad, url: 'javascript:alert(4)', kind: bad }, { title: 'Figma', url: 'https://www.figma.com/x?a=1&b="2"', kind: 'figma' }], more: 0 },
    relations: { items: [{ key: 'r', title: bad, connection: 'required_by', note: evil }], more: 0 }, prs: { items: [{ number: 5, title: bad, url: 'javascript:alert(5)', state: 'open', check: { label: bad, tone: 'bad', blocking: 1 } }], more: 0 },
    branches: { items: [{ name: bad, worktree: 'w', rigs: [bad], running: true }], more: 0 },
    threads: { open: 1, total: 1, more: 0, items: [{ id: 'i', url: 'javascript:alert(6)', anchor: { ac: bad }, open: true, outdated: false, count: 1, last: { author: bad, at: '2026-12-01T00:00:00Z', text: `${evil} ${bad}` } }] },
    totals: { met: 1, of: 2, not_met: 0, unclaimed: 0 }, acStrip: 'm-', acIds: ['AC-1', `AC-2${evil}`], acSections: [{ label: evil, from: 0 }], acs: null, acsNote: bad, textSource: 'caliber', errors: [{ label: bad }], ...o });
  const built = { models: [mk('p1')], ctx: { slug: 's', now: 1, screen: 'project', projectName: 's', leftOut: 0, fetchedAt: bad, note: '', errors: [{ label: bad }], match: null }, pinCandidates: [] };
  const out = renderFit(built, { branch: bad, screen: 'project' });
  lacks(out, '<img', '</script><script>alert', 'href="javascript', 'href="data:', '<!--', 'tok_secret');
  has(out, '&lt;img src=x onerror=alert(1)&gt;', 'href="https://www.figma.com/x?a=1&amp;b=&quot;2&quot;"', 'id="acl"', '\\u003c/script');
  // a project of 20 PRDs with 100 ACs each: the page is AC data (one char and one id per AC), well under the budget
  const many = { ...built, models: Array.from({ length: 20 }, (_, i) => mk(`p${i}`, { acIds: Array.from({ length: 100 }, (_, j) => `AC-${j + 1}`), acStrip: 'mvxue-'.repeat(17).slice(0, 100), acSections: [{ label: 'A', from: 0 }] })) };
  const big = renderFit(many, { branch: '', screen: 'project' });
  if (big.length > PAGE_BUDGET) throw new Error(`page ${big.length} bytes`);
  has(big, '"p19":{"ids":["AC-1"');
  // the rig page: the matched PRD open, the pin list
  const rg = renderFit({ ...built, ctx: { ...built.ctx, screen: 'rig', match: { key: 'p1', pinned: false, fuzzy: true, hits: [bad] } }, pinCandidates: [{ key: 'q', title: bad }] }, { branch: '', screen: 'rig', rig: bad });
  lacks(rg, '<img');
  has(rg, 'Not this one? Pin a PRD', 'data-pin="q"', ' open data-key="p1"');
}

/**
 * The model on made-up data in the shapes Caliber really answers with (recorded 2026-12-03; no client text): fetchProject's
 * calls, deadline and failures, and buildPage's numbers, AC strip, notes, lists and errors.
 */
async function modelTests(eq, has) {
  const spec = (key, title, acs) => ({ key, title, kind: 'prd', status: 'approved', version: 3, url: `https://cal.example/define/${key}`,
    delivery_status: 'implemented', delivery_version: 3, delivery_note: 'PR #11', delivery_by: 'Ann', delivery_at: '2026-11-30T10:00:00Z',
    links: [{ label: 'Design frame', url: 'https://figma.example/f', kind: 'figma' }, { label: 'Bad', url: 'javascript:alert(1)', kind: 'other' }],
    relations: [{ key: `${key}-tech`, title: 'Tech', connection: 'child' }, { key: 'beta', title: 'Beta', connection: 'required_by', note: 'Beta needs the sign-in.' }],
    content: `---\nkey: ${key}\n---\n# ${title}\n## Sign in\n${acs.slice(0, 2).map((a) => `- **${a}** Text of ${a}.`).join('\n')}\n## Sign out\n${acs.slice(2).map((a) => `- **${a}** Text of ${a}.`).join('\n')}\n` });
  const deliv = (key, prs, criteria) => ({ key, status: 'merged', criteria, specs: [{ key, kind: 'prd' }, { key: `${key}-tech`, kind: 'tech_spec' }],
    next_action: { text: 'Set to implemented' }, attention: [], stages: { checks: { blocked: 0 } },
    tracks: [{ repo: 'org/app', prs: prs.map(([number, state, merged_at, check]) => ({ repo: 'org/app', number, title: `PR ${number}`, url: `https://github.com/org/app/pull/${number}`, state, check, blocking: 0, merged_at, spec: key })) }] });
  const check = (spec_key, verdicts, unmet = [], elsewhere = [], label = 'Passed', key = 'passed') => ({ change: { pr_number: 0, display: { key, label } },
    checks: { conformance: { spec_key, state: 'not_required', verdicts: { met: 0, violated: 0, missing: 0, unclear: 0, elsewhere: 0, ...verdicts }, unmet, elsewhere } } });
  const comments = { threads: [
    { id: 't1', kind: 'criterion', status: 'resolved', outdated: false, criterion: 2, section: null, url: 'https://cal.example/t1', comments: [{ author: 'Ann', body: 'old', created_at: '2026-11-01T00:00:00Z' }] },
    { id: 't2', kind: 'text', status: 'open', outdated: false, criterion: null, section: 'Sign out', url: 'https://cal.example/t2', comments: [{ author: 'Bo', body: 'a', created_at: '2026-11-02T00:00:00Z' }, { author: 'Cy', body: 'x'.repeat(500), created_at: '2026-11-05T00:00:00Z' }] },
    { id: 't3', kind: 'criterion', status: 'open', outdated: true, criterion: 1, section: null, url: 'javascript:x', comments: [{ author: 'Di', body: 'newer', created_at: '2026-11-09T00:00:00Z' }] },
  ] };
  const replies = {
    get_project: () => ({ project: { name: 'Example', slug: 'ex', repositories: [{ key: 'org/app' }] }, spec_url: 'https://cal.example/define/{key}',
      specs: [{ key: 'alpha', kind: 'prd', title: 'Alpha', status: 'approved', version: 3 }, { key: 'alpha-tech', kind: 'tech_spec', title: 'Alpha tech', status: 'approved', version: 2 },
        { key: 'beta', kind: 'prd', title: 'Beta', status: 'draft', version: 1 }] }),
    read_spec: (a) => (a.key === 'alpha' ? spec('alpha', 'Alpha', ['AC-1', 'AC-2', 'AC-3', 'AC-4']) : spec('beta', 'Beta', ['AC-1', 'AC-2'])),
    get_deliverable: (a) => (a.key === 'alpha' ? deliv('alpha', [[11, 'merged', '2026-11-20T00:00:00Z', 'passed'], [12, 'open', '', 'pending']], { met: 3, of: 5, not_met: 0, unclaimed: 0 })
      : deliv('beta', [[11, 'merged', '2026-11-20T00:00:00Z', 'passed']], { met: 0, of: 2, not_met: 0, unclaimed: 0 })),
    list_comments: (a) => (a.key === 'alpha' ? comments : { threads: [] }),
    get_check_status: (a) => (a.head_branch ? check('alpha', { met: 2, unclear: 2 }, [{ id: 'AC-3', status: 'unclear' }, { id: 'AC-4', status: 'unclear' }], [], 'Checked', 'checked')
      : a.pr_number === 11 ? check('alpha-tech', { met: 2, violated: 1, elsewhere: 1 }, [{ id: 'AC-2', status: 'violated', note: 'n' }], [{ id: 'AC-4', note: 'in #12' }])
        : check('alpha', { met: 1 }, [], [], 'Pending', 'pending')), // #12 judged one AC only: it says nothing per AC
  };
  const serve = (handlers, calls, { fail = () => false, slow = () => 0 } = {}) => async (body) => {
    if (body.method === 'notifications/initialized') return { status: 202, text: '' };
    if (body.method === 'initialize') return { status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result: {} }) };
    const { name, arguments: a } = body.params;
    calls.push([name, a]);
    if (slow(name, a)) await new Promise((r) => setTimeout(r, slow(name, a)));
    if (fail(name, a)) return { status: 500, text: 'Bearer secret-token' };
    return { status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result: { structuredContent: handlers[name](a) } }) };
  };
  const pickAll = (catalog) => catalog.filter((c) => c.kind === 'prd').map((c) => c.key);

  // every call is a read tool, carries the project, and the own branch is asked by name only (head_sha would create a check)
  let calls = [];
  const raw = await fetchProject({ slug: 'ex', pick: pickAll, own: { branch: 'feature/alpha', base: 'main', sha: 'abc' } }, serve(replies, calls));
  eq(calls.every(([n, a]) => READ_TOOLS.includes(n) && a.project === 'ex'), true);
  eq(calls.filter(([n]) => n === 'get_check_status').map(([, a]) => a).sort((x, y) => String(x.pr_number).localeCompare(String(y.pr_number))),
    [{ project: 'ex', pr_number: 11, repo: 'org/app' }, { project: 'ex', pr_number: 12, repo: 'org/app' }, { project: 'ex', head_branch: 'feature/alpha', base_branch: 'main' }]);
  eq(calls.filter(([n, a]) => n === 'get_check_status' && a.pr_number === 11).length, 1); // a PR two PRDs share is asked once
  eq([raw.errors, raw.leftOut], [[], 0]);

  // project page: Caliber's numbers; per AC the PR checks, open first, the first with a verdict wins
  const m = { slug: 'ex', specs: [], prds: [], techs: [], match: null };
  const pg = buildPage({ raw, m });
  const a = pg.models.find((x) => x.key === 'alpha');
  eq(pg.models.map((x) => [x.key, x.group]), [['alpha', 'implemented'], ['beta', 'implemented']]); // same delivery step: title order
  eq(a.totals, { met: 3, of: 5, not_met: 0, unclaimed: 0 });
  eq([a.acIds, a.acStrip, a.acSections], [['AC-1', 'AC-2', 'AC-3', 'AC-4'], 'mvme', [{ label: 'Sign in', from: 0 }, { label: 'Sign out', from: 2 }]]);
  eq(a.acsNote, 'Checks mark 2 met; Caliber counts 3.');
  eq(a.acs, null); // no AC text on the project page
  eq([a.delivery.tone, a.stage.label, a.textSource], ['ok', 'merged', 'caliber']);
  eq(a.specs.map((s) => [s.key, s.kind, s.url]), [['alpha-tech', 'tech_spec', 'https://cal.example/define/alpha-tech']]);
  eq(a.links.items.map((l) => l.url), ['https://figma.example/f', null]); // http(s) or null
  eq(a.relations.items, [{ key: 'beta', title: 'Beta', connection: 'required_by', note: 'Beta needs the sign-in.' }]); // the child is in specs
  eq(a.prs.items.map((p) => [p.number, p.state, p.check.label, p.check.tone]), [[12, 'open', 'Pending', 'warn'], [11, 'merged', 'Passed', 'ok']]);
  eq([a.threads.open, a.threads.total, a.threads.items.map((t) => t.id)], [2, 3, ['t3', 't2', 't1']]); // open first, then newest
  eq([a.threads.items[0].anchor, a.threads.items[0].url, a.threads.items[1].anchor, a.threads.items[1].last.author, a.threads.items[1].last.text.length, a.threads.items[1].count],
    [{ ac: 'AC-1' }, null, { section: 'Sign out' }, 'Cy', 280, 2]);
  eq(pg.pinCandidates, []);
  eq([pg.ctx.projectName, pg.ctx.repo, pg.ctx.errors, pg.ctx.match], ['Example', 'org/app', [], null]);

  // rig page: the matched PRD only, its own branch first, full AC text, pin candidates for the rest
  const mr = { ...m, match: { prd: { fm: { key: 'alpha' } }, hits: [], fuzzy: false, pinned: true } };
  const rg = buildPage({ raw, m: mr, screen: 'rig', own: { name: 'feature/alpha', sha: 'abc', path: '/w/alpha', rigs: [{ rig: 'alpha-rig', running: 1 }] } });
  const r = rg.models[0];
  eq([rg.models.length, r.acStrip, r.acsNote], [1, 'mmuu', 'Checks mark 2 met; Caliber counts 3.']);
  eq(r.acs.map((x) => [x.id, x.status, x.source]), [['AC-1', 'met', 'this branch'], ['AC-2', 'met', 'this branch'], ['AC-3', 'unclear', 'this branch'], ['AC-4', 'unclear', 'this branch']]);
  eq(r.acs[0].text, 'Text of AC-1.');
  eq(r.branches.items, [{ name: 'feature/alpha', sha: 'abc', worktree: 'alpha', rigs: ['alpha-rig'], running: true }]);
  eq(rg.pinCandidates, [{ key: 'beta', title: 'Beta' }]);
  eq(rg.ctx.match, { key: 'alpha', pinned: true, fuzzy: false, hits: [] });

  // one failing call empties only its own fields, with a printable label; the error text never reaches the model
  calls = [];
  const bad = await fetchProject({ slug: 'ex', pick: pickAll }, serve(replies, calls, { fail: (n, x) => n === 'list_comments' && x.key === 'alpha' }));
  const b = buildPage({ raw: bad, m }).models.find((x) => x.key === 'alpha');
  eq([b.threads.total, b.totals.met, b.acStrip, b.errors], [0, 3, 'mvme', [{ call: 'list_comments', label: 'comments unavailable' }]]);
  eq(JSON.stringify(bad).includes('secret'), false);
  eq(calls.filter(([n, x]) => n === 'list_comments' && x.key === 'alpha').length, 2); // one retry for an early failure

  // a reply in the wrong shape (an error object) is a failure: retried once, then a printable error, never silently empty
  let first = true;
  const flaky = { ...replies, get_project: (x) => (first ? ((first = false), { error: 'busy' }) : replies.get_project(x)) };
  const fl = buildPage({ raw: await fetchProject({ slug: 'ex', pick: pickAll }, serve(flaky, [])), m });
  eq([fl.models.length, fl.ctx.errors, fl.models.find((x) => x.key === 'alpha').totals.met], [2, [], 3]);
  const broken = { ...replies, get_project: () => ({ error: 'busy' }), list_comments: () => ({ error: 'busy' }) };
  const bk = buildPage({ raw: await fetchProject({ slug: 'ex', pick: pickAll }, serve(broken, [])), m });
  eq(bk.ctx.errors, [{ call: 'get_project', label: 'project list unavailable' }]);

  // a call past the budget is cut and the fetch still returns in time; a PR check cut is counted, not an error
  const t = Date.now();
  const late = await fetchProject({ slug: 'ex', pick: pickAll }, serve(replies, [], { slow: (n, x) => (n === 'read_spec' && x.key === 'beta') || (n === 'get_check_status' && x.pr_number === 12) ? 600 : 0 }), { budget: 300 });
  eq(Date.now() - t < 550, true);
  eq([late.errors, late.leftOut], [[{ call: 'read_spec', key: 'beta', why: 'late' }], 1]);

  // no token: the repo's own files, nothing from Caliber, no errors
  const ml = { slug: 'ex', specs: [{ fm: { key: 'alpha', kind: 'prd', title: 'Alpha', status: 'draft' }, body: '## A\n- AC-1 one\n- AC-2 two\n' }], prds: [{ fm: { key: 'alpha', kind: 'prd', title: 'Alpha' } }], techs: [], match: null };
  const nt = buildPage({ raw: null, m: ml, note: 'missing' });
  eq([nt.models.length, nt.models[0].textSource, nt.models[0].acStrip, nt.models[0].totals, nt.models[0].acsNote, nt.ctx.note], [1, 'local', '--', null, null, 'missing']);

  // Caliber unreachable: connect fails → one page-level error, every PRD still listed from the repo
  const down = await fetchProject({ slug: 'ex', pick: pickAll }, async () => { throw new Error('Bearer secret-token'); });
  const dn = buildPage({ raw: down, m: ml });
  eq([dn.ctx.note, dn.ctx.errors, dn.models.length], ['unreachable', [{ call: 'connect', label: 'Caliber unreachable' }], 1]);
  has(JSON.stringify(dn), '"key":"alpha"');
}

async function selfTest() {
  const eq = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw new Error(`got ${JSON.stringify(got)} want ${JSON.stringify(want)}`); };
  const has = (out, ...wants) => { for (const w of wants) if (!out.includes(w)) throw new Error(`missing ${JSON.stringify(w)} in\n${out}`); };
  const lacks = (out, ...nots) => { for (const w of nots) if (out.includes(w)) throw new Error(`unexpected ${JSON.stringify(w)}`); };

  // frontmatter as the real files have it: type, quoted description, a tags array
  const fm = frontmatter('---\ncaliber: 1\nkey: pop-ups\nkind: prd\ntitle: Pop-ups\nstatus: in_review\nversion: 3\nparent: null\ntype: PRD\ndescription: "Pop-up system: six surfaces, the \'backend\' contract."\nresource: "https://app.caliberhq.io/projects/multipluscard/define/pop-ups"\ntags: ["pop-ups", "dialogs"]\n---\nbody');
  eq([fm.key, fm.kind, fm.parent, fm.type, fm.version, fm.tags], ['pop-ups', 'prd', '', 'PRD', '3', '["pop-ups", "dialogs"]']);
  has(fm.description, 'six surfaces');
  eq(frontmatter('---\nkey: x\ntitle: A — technical specification\n---').title, 'A — technical specification');

  // ACs: the three real lines (out of order), sub-items belong to their AC, prose is not one
  const acs = criteria(`Cites login AC-3 in prose.
- **AC-1** The app supports exactly six pop-up surfaces: **Dialog**, **Toast** and **Banner**.
- **AC-2** Each surface is permitted at one or more of three **blocking levels**, and never outside them:
  - **Hard block** only for update.
  - **Soft block** any.
- **AC-81** Each surface is left only in the ways listed for its level:
  - Close button.

Closing paragraph.
- **AC-1** duplicate`);
  eq(acs.map((a) => a[0]), ['AC-1', 'AC-2', 'AC-81']);
  eq(acs[0], ['AC-1', 'The app supports exactly six pop-up surfaces: Dialog, Toast and Banner.', []]);
  eq(acs[1][2], ['Hard block only for update.', 'Soft block any.']);
  eq(acs[2][2], ['Close button.']);

  // matching, with the real rigs and specs
  const p = (key, title) => ({ fm: { key, title, kind: 'prd' } });
  const prds = [p('catalogues', 'Catalogues'), p('home', 'Home'), p('pop-ups', 'Pop-ups'), p('design-system', 'Design system'), p('onboarding', 'Onboarding flow')];
  const techs = [{ fm: { key: 'pop-ups-tech', title: 'Pop-ups — technical specification', kind: 'tech_spec', parent: 'pop-ups' } },
    { fm: { key: 'sync-engine', title: 'Sync engine', kind: 'tech_spec', parent: 'onboarding' } }];
  const m = (rig, branch) => matchPrd(prds, techs, { rig, branch });
  eq(m('catalogue', 'main').prd?.fm.key, 'catalogues'); // plural
  eq(m('home-screen', 'home-screen').prd?.fm.key, 'home'); // one strong token covers the whole key
  eq(m('fix-failing-tests', 'fix/failing-tests').prd, null);
  eq(m('simple-design-review', '').prd, null); // "design" alone is not "design-system"
  eq(m('simple-design-review', '').tie, []);
  eq(m('design-system-rework', '').prd?.fm.key, 'design-system');
  eq(m('catalogue', 'feature/pop-ups').prd?.fm.key, 'pop-ups'); // feature/<key> is decisive
  eq(m('x', 'feature/sync-engine').prd?.fm.key, 'onboarding'); // via a tech spec
  eq(m('popups', 'main').prd?.fm.key, 'pop-ups'); // joined form
  eq(m('sync-engine', '').prd?.fm.key, 'onboarding'); // a tech spec counts for its parent
  eq(m('pop-ups-catalogues', '').prd, null); // tie
  eq(m('pop-ups-catalogues', '').tie.length, 2);
  // a typo in the rig or branch name (one letter, words of 6+ letters)
  const withCh = [...prds, p('challenges', 'Challenges')];
  eq(matchPrd(withCh, techs, { rig: 'feature-challanges', branch: 'feature/challanges' }).prd?.fm.key, 'challenges');
  eq(matchPrd(withCh, techs, { rig: 'x', branch: 'feature/chalenges' }).prd?.fm.key, 'challenges');
  eq(matchPrd(withCh, techs, { rig: 'onbaording', branch: '' }).prd, null); // swapped letters are two edits: no match
  eq(matchPrd(withCh, techs, { rig: 'hone', branch: '' }).prd, null); // short words need the exact form
  eq(similar('catalogue', 'catalogues'), true); eq(similar('home', 'hose'), false);

  // the allowlist: writes are refused before anything is posted
  let posted = 0;
  const counting = async () => { posted++; return { status: 200, text: '{}' }; };
  for (const name of ['save_spec', 'approve_spec', 'set_delivery_status', 'check', 'add_comment', 'reply_comment', 'resolve_comment']) {
    let refused = false;
    try { await send(counting, { method: 'tools/call', params: { name, arguments: {} } }); } catch { refused = true; }
    if (!refused) throw new Error(`${name} was sent`);
  }
  // the page's request path adds the three comment tools, nothing else
  for (const name of ['save_spec', 'approve_spec', 'set_delivery_status', 'set_spec_status', 'check', 'fix', 'file_bug', 'upload_comment_attachment']) {
    let refused = false;
    try { await send(counting, { method: 'tools/call', params: { name, arguments: {} } }, true); } catch { refused = true; }
    if (!refused) throw new Error(`${name} was sent on the comment path`);
  }
  eq(posted, 0);
  for (const name of ['add_comment', 'reply_comment', 'resolve_comment', 'read_spec']) eq(allowed('tools/call', { name }, true), true);
  eq(allowed('tools/call', { name: 'add_comment' }), false);
  eq(allowed('tools/call', { name: 'read_spec' }), true);
  eq(allowed('resources/read', {}), false);
  try { READ_TOOLS.push('save_spec'); throw new Error('list is not frozen'); } catch (e) { if (e.message === 'list is not frozen') throw e; }

  const dir = mkdtempSync(join(tmpdir(), 'pr-caliber-'));
  PINS = join(dir, 'pins', 'pins.json'); // never the person's pins
  try {
    eq(render({ dir, branch: 'x' }), null); // nothing linked
    mkdirSync(join(dir, '.caliber', 'specs'), { recursive: true });
    writeFileSync(join(dir, 'CLAUDE.md'), `# x
<!-- caliber:start v=18 -->
## Caliber
Caliber project \`multipluscard\` (MultiPlusCard) holds this repo's specs (\`.caliber/specs/\`) and checks its pull requests. Call \`get_project(project="other")\` only when needed.
<!-- caliber:end -->
`);
    const spec = (name, text) => writeFileSync(join(dir, '.caliber', 'specs', name), text);
    const R = 'https://app.caliberhq.io/projects/multipluscard/define';
    spec('index.md', '# index\n');
    spec('pop-ups.md', `---\ncaliber: 1\nkey: pop-ups\nkind: prd\ntitle: "Pop-ups <b>x</b>"\nstatus: in_review\nversion: 3\nparent: null\ntype: PRD\ndescription: "Pop-up system."\nresource: "${R}/pop-ups"\ntags: ["pop-ups"]\n---\n# Pop-ups\n- **AC-1** A pop-up shows once per day.\n- **AC-2** It can be <dismissed> & more:\n  - sub item\n- **AC-81** Left in listed ways.\n`);
    spec('pop-ups-tech.md', `---\nkey: pop-ups-tech\nkind: tech_spec\ntitle: Pop-ups — technical specification\nstatus: in_review\nversion: 1\nparent: pop-ups\nresource: ${R}/pop-ups-tech\n---\nbody AC-9\n`);
    spec('catalogues.md', `---\nkey: catalogues\nkind: prd\ntitle: Catalogues\nstatus: approved\nversion: 5\nresource: javascript:alert(1)\n---\n- **AC-24** Cards\n- **AC-31** Detail\n`);
    spec('brief.md', '---\nkey: q4-cleanup\nkind: brief\ntitle: Q4 cleanup\nstatus: draft\n---\n');

    let out = render({ dir, branch: 'feature/pop-ups' });
    has(out, '· <span class="mono">multipluscard</span>', '/projects/multipluscard/assure/branch/feature/pop-ups', 'Pop-ups &lt;b&gt;x&lt;/b&gt;', 'class="pill p-out">in review<',
      'Pop-ups — technical specification', 'class="kind">brief<', 'Q4 cleanup', 'It can be &lt;dismissed&gt; &amp; more:', 'sub item', '<details class="crit"><summary>');
    lacks(out, '<b>x</b>', 'AC-9', 'javascript:', 'class="cm"', 'Corner = open comments', 'class="bar"', 'Status fetched', 'covered');
    eq(out.indexOf('pop-ups|AC-81') > out.indexOf('pop-ups|AC-2'), true);
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'popups' });
    has(out, '<details class="row" open>', 'technical specification');
    lacks(out, 'Matched on');
    eq(out.indexOf('Catalogues') > out.indexOf('<details class="others"><summary class="sl"><span>Not this one? Pin a PRD</span>'), true); // the others only in the folded picker
    has(out, 'data-pin="catalogues"');
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'team' });
    has(out, 'No PRD matches rig <span class="mono">team</span>', '<span>PRDs</span>', 'Catalogues');
    has(out, 'data-pin="pop-ups"', 'data-pin="catalogues"', 'Pin one to show it here');
    // fuzzy: no name matches, the specs' text does (rare words weigh more); a weak or even spread of hits is no guess
    const fp = (key, body) => ({ fm: { key, title: key, kind: 'prd' }, body });
    const fprds = [fp('test-mode', 'Support impersonation shows a strip. impersonation ends on logout. impersonation banner.'), fp('account', 'Share the card with family.'), fp('home', 'The home screen with a card and impersonation once.')];
    eq([matchPrd(fprds, [], { rig: 'impersonation-fix', branch: 'fix/impersonation', fuzzy: true }).prd?.fm.key, matchPrd(fprds, [], { rig: 'impersonation-fix', branch: 'fix/impersonation' }).prd], ['test-mode', null]);
    eq(matchPrd(fprds, [], { rig: 'x', branch: 'fix/failing-tests', fuzzy: true }).prd, null); // noise words only
    eq(fuzzyPrd(fprds, [], ['card']).prd, null); // two PRDs, about equally
    eq(fuzzyPrd(fprds, [], ['card']).ranked.length, 2);
    eq(matchPrd(fprds, [], { rig: 'notif', branch: '', fuzzy: true }).prd, null);
    // the fuzzy guess says it is one and offers the others to pin, open
    spec('quokka.md', '---\nkey: quokka\nkind: prd\ntitle: Marsupials\nstatus: draft\n---\nA wombatoid quokka. The wombatoid smiles. wombatoid days.\n- **AC-1** Q.\n');
    out = render({ dir, branch: 'fix/wombatoid', screen: 'rig', rig: 'smiles' }); // only the text says wombatoid
    has(out, 'Best guess for rig <span class="mono">smiles</span>', '<details class="others" open>', 'Marsupials');
    // pins: a pinned PRD is the rig's, ahead of any match; per rig; unpin goes back; the page's action is checked
    setPin({ dir, rig: 'team', branch: 'x' }, 'catalogues');
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'team' });
    has(out, 'Pinned to rig <span class="mono">team</span>', 'class="pin on" data-pin="">Unpin<', '<span>Other PRDs</span>');
    eq(out.indexOf('Catalogues') < out.indexOf('<details class="others"'), true);
    eq(load({ dir, branch: 'x', screen: 'rig', rig: 'popups' }).match.prd.fm.key, 'pop-ups'); // another rig: its own match
    setPin({ dir, rig: 'popups', branch: 'x' }, 'catalogues');
    eq(load({ dir, branch: 'x', screen: 'rig', rig: 'popups' }).match.pinned, true); // a pin wins over a name match
    setPin({ dir, rig: 'popups', branch: 'x' }, null);
    eq(load({ dir, branch: 'x', screen: 'rig', rig: 'popups' }).match.prd.fm.key, 'pop-ups');
    eq(load({ dir, branch: 'x', screen: 'project' }).match, null); // the project screen has no pins
    const env = { PR_SCREEN: 'rig', PR_RIG: 'team', PR_CWD: dir };
    eq(pinAct(env, { key: 'pop-ups' }), { key: 'pop-ups' }); eq(load({ dir, branch: '', screen: 'rig', rig: 'team' }).match.prd.fm.key, 'pop-ups');
    eq(pinAct(env, { key: '' }), { key: null }); eq(load({ dir, branch: '', screen: 'rig', rig: 'team' }).match.pinned, undefined);
    const pinRefused = (e2, a) => { try { pinAct(e2, a); } catch (x) { return x.message; } return 'not refused'; };
    eq([pinRefused({ ...env, PR_SCREEN: 'project' }, { key: 'pop-ups' }), pinRefused(env, { key: 'nope' }), pinRefused(env, { key: '../x' }), pinRefused(env, { key: 3 })],
      ['A PRD is pinned on a rig or an agent', 'No PRD nope here', 'No PRD given', 'No PRD given']);
    writeFileSync(PINS, 'not json'); eq(readPins(), {}); // a broken file is no pins
    rmSync(join(dir, '.caliber', 'specs', 'quokka.md'));
    eq(wants({ dir, branch: 'x', screen: 'rig', rig: 'popups' }).keys, ['pop-ups', 'pop-ups-tech']);
    eq(wants({ dir, branch: 'x', screen: 'rig', rig: 'team' }).keys, []);
    eq(wants({ dir, branch: 'x' }).keys, ['catalogues', 'pop-ups', 'pop-ups-tech']);

    // server part, recorded replies shaped like the real ones; no network
    const text = (o) => ({ content: [{ type: 'text', text: JSON.stringify(o) }] });
    const calls = [];
    const fake = async (body) => {
      const a = body.params?.arguments;
      calls.push(body.method === 'tools/call' ? [body.params.name, a] : body.method);
      const reply = (result) => ({ status: 200, text: `event: message\ndata: ${JSON.stringify({ jsonrpc: '2.0', id: body.id, result })}\n\n` });
      if (body.method !== 'tools/call') return reply({});
      if (body.params.name === 'read_spec') {
        const d = { 'pop-ups': { status: 'in_review', delivery_status: 'in_progress', open_threads: 3 }, 'pop-ups-tech': { status: 'approved', delivery_status: 'not_started', open_threads: 0 } }[a.key];
        return reply(text({ key: a.key, kind: 'prd', title: 'T', version: 3, approved_by: 'SECRET-NAME', ...d, url: `${R}/${a.key}`, content: '---\ncaliber: 1 SECRET-CONTENT' }));
      }
      if (body.params.name === 'list_comments') return reply(text({ key: a.key, version: 3, open_threads: 4, threads: [
        { id: '1', kind: 'criterion', status: 'open', criterion: 'AC-81', comments: [{ author: 'Ana', created_at: '2026-11-29T10:00:00Z', body: 'COMMENT-BODY </script><img src=x onerror=alert(1)>' }] },
        { id: '2', kind: 'criterion', status: 'open', criterion: 'AC-81', comments: [{ author: 'Bo', created_at: '2026-11-30T09:00:00Z', body: 'x'.repeat(2000) }] },
        { id: '6', kind: 'criterion', status: 'resolved', criterion: 'AC-81', comments: [{ author: 'Cy', body: 'RESOLVED-BODY' }] },
        { id: '3', kind: 'criterion', status: 'resolved', criterion: 'AC-24', comments: [] },
        { id: '4', kind: 'text', status: 'open', criterion: null, comments: [] },
        { id: '5', kind: 'criterion', status: 'open', criterion: 'AC-2', comments: [] }] }));
      if (body.params.name === 'get_check_status') return reply(text({ change: { repo: 'x/y', pr_number: 98, state: 'open', head_branch: a.head_branch, head_sha: a.head_sha, display: { key: 'checked', label: 'Checked, 2 open findings', reason: 'r' } } }));
      return reply(text({ findings: [
        { id: '1', kind: 'code', category: 'conformance', title: 'Overlay text does not meet AC-2', severity: 'high', path: 'lib/secret/path.dart', description: 'See AC-81 for detail DESCRIPTION-TEXT', evidence: 'EVIDENCE-SNIPPET', status: 'open' },
        { id: '2', kind: 'code', category: 'correctness', title: 'Null check mentions AC-1', path: 'lib/other.dart' },
        { id: '3', kind: 'code', category: 'conformance', title: 'Other PRD problem AC-24', path: 'lib/o.dart' }] }));
    };
    const got = await serverStatus({ slug: 'multipluscard', keys: ['pop-ups', 'pop-ups-tech'], commentKeys: ['pop-ups'], check: { branch: 'feature/pop-ups', sha: 'e1ff', base: 'main' } }, fake);
    eq(got.specs['pop-ups'], { status: 'in_review', delivery: 'in_progress', open_threads: 4, version: 3, url: `${R}/pop-ups` }); // open count from the threads themselves
    eq(got.check, { label: 'Checked, 2 open findings', pr: 98, repo: 'x/y', conformance: null, open: 3, acs: { 'AC-2': ['Overlay text does not meet AC-2'], 'AC-81': ['Overlay text does not meet AC-2'], 'AC-24': ['Other PRD problem AC-24'] }, sha: 'e1ff' });
    eq(got.threads, { 'pop-ups': { 'AC-81': 2, 'AC-2': 1 } });
    eq(calls.filter((c) => c[0] === 'list_comments').length, 1);
    eq(calls.find((c) => c[0] === 'list_comments')[1], { project: 'multipluscard', key: 'pop-ups', state: 'all' }); // open and resolved in one call
    eq(calls.filter(Array.isArray).every((c) => c[1].project === 'multipluscard'), true);
    eq(calls.find((c) => c[0] === 'list_findings')[1], { project: 'multipluscard', pr_number: 98, status: 'counts_as_open', kind: 'code' });
    eq(calls.find((c) => c[0] === 'get_check_status')[1], { project: 'multipluscard', head_branch: 'feature/pop-ups', head_sha: 'e1ff', base_branch: 'main' });
    eq(calls.every((c) => typeof c === 'string' ? ['initialize', 'notifications/initialized'].includes(c) : ['get_project', 'read_spec', 'get_check_status', 'list_findings', 'list_comments'].includes(c[0])), true);
    eq(await serverStatus({ slug: 's', keys: ['x'] }, async () => { throw new Error('Bearer secret-token'); }), null);
    eq(await serverStatus({ slug: 's', keys: ['x'] }, async () => ({ status: 401, text: '' })), null);

    out = render({ dir, branch: 'feature/pop-ups', status: got });
    has(out, 'data-id="pop-ups|AC-81" title="AC-81 · Unknown · 2 open comments ·', '>81<i class="cm">2</i>', '>2<i class="cm"></i>', 'Corner = open comments');
    // comments reach the page only as escaped data inside the sheet blob
    const noBlob = out.replace(/<script type="application\/json"[\s\S]*?<\/script>/, '');
    lacks(noBlob, 'COMMENT-BODY', 'Ana', 'RESOLVED-BODY', 'onerror');
    has(out, 'COMMENT-BODY \\u003c/script\\u003e\\u003cimg', '"author":"Ana","at":"2026-11-29"', '"more":true', '"resolved":1');
    lacks(out, '<img', 'RESOLVED-BODY', 'x'.repeat(1600)); // capped at 1500, resolved bodies not kept
    eq(out.split('</script>').length, 5); // blob, sheet code, fold code, document viewer
    eq(out.split('id="sheet"').length, 2); // one sheet per page, tiles in several cards each have their own AC
    has(out, 'data-id="pop-ups|AC-1"', 'data-id="catalogues|AC-24"', '"pop-ups|AC-81":{', '"catalogues|AC-24":{');
    has(out, '"comments":2', '"link":"https://app.caliberhq.io/projects/multipluscard/define/pop-ups"');
    eq(wants({ dir, branch: 'x', screen: 'project' }).commentKeys, ['catalogues', 'pop-ups', 'pop-ups-tech']); // PRDs first, then the rest, for their comment counts
    eq((await serverStatus({ slug: 's', keys: [], commentKeys: ['x'] }, async () => ({ status: 500, text: '' }))), null); // failure: no markers
    eq(render({ dir, branch: 'x', status: null }).includes('class="cm"'), false);

    // pages with the server data (project screen, rig screen) never show spec content, evidence, paths or descriptions
    out = render({ dir, branch: 'feature/pop-ups', status: got });
    has(out, '<span class="cmt">4 comments</span>', 'title="Delivery (whole spec): in progress"', '</span>2/5</span>', '<i class="on"></i>', 'Status fetched');
    lacks(out, 'Delivery: ', '(2 of 5)', '>Open<', 'class="board"', 'Board by');
    out = render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: got });
    has(out, '<span class="k">Check</span><span class="v">Checked, 2 open findings · 3 open findings', 'ACs with open findings: AC-2, AC-81', 'Overlay text does not meet AC-2');
    lacks(out, 'AC-24');
    eq(render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: { ...got, check: { label: 'Checked, 2 open findings', open: 2 } } }).split('2 open findings').length, 2); // said once
    lacks(out, 'SECRET-CONTENT', 'SECRET-NAME', 'EVIDENCE-SNIPPET', 'lib/secret', 'DESCRIPTION-TEXT', 'covered');
    eq(render({ dir, branch: 'x', status: { ...got, skipped: 4 } }).includes('comment counts for 4 specs left out'), true);

    // AC tile states and the sheet (escaping)
    out = render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: got });
    has(out, 'class="tile probable" data-id="pop-ups|AC-2"', 'class="tile probable" data-id="pop-ups|AC-81"', 'class="tile none" data-id="pop-ups|AC-1"'); // finding → red; in_progress → grey
    has(out, 'title="AC-2 · Probably violated (from findings) · 1 open comment · It can be &lt;dismissed&gt; &amp; more:"');
    const done = { specs: { 'pop-ups': { delivery: 'implemented' } }, check: { open: 1, acs: { 'AC-2': ['T'] } } };
    out = render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: done });
    has(out, 'class="tile none" data-id="pop-ups|AC-1"', 'class="tile probable" data-id="pop-ups|AC-2"');
    has(render({ dir, branch: 'x' }), 'class="tile none" data-id="pop-ups|AC-1"', 'class="tile none" data-id="catalogues|AC-24"'); // no server: unknown
    const evil = sheet({ 'k|AC-1': { n: 'AC-1', state: 'x', text: '</script><img src=x onerror=alert(1)> & "q"', subs: ['<b>'], findings: ['</script>'] } });
    eq(evil.split('</script>').length, 3); // the blob and the code: two closing tags, none from the data
    has(evil, '\\u003c/script\\u003e', '\\u0026');
    lacks(evil, '<img', 'innerHTML');
    eq(sheet({}), '');
    new Function(/<script>([\s\S]*?)<\/script>/.exec(evil)[1]); // the sheet's script parses

    // work: branches, worktrees, rigs by cwd, PRs; recorded git and rig output, no rig CLI needed
    const wt = parseWorktrees(`worktree /h/mpc
HEAD aaa
branch refs/heads/main

worktree /h/mpc/.claude/worktrees/home-screen
HEAD bbb
branch refs/heads/feature/pop-ups

worktree /h/mpc/.claude/worktrees/old
HEAD ccc
detached
`);
    eq(wt, [{ path: '/h/mpc', branch: 'main' }, { path: '/h/mpc/.claude/worktrees/home-screen', branch: 'feature/pop-ups' }, { path: '/h/mpc/.claude/worktrees/old', branch: null }]);
    const refs = parseRefs('main\t1700000000\taaa\nfeature/pop-ups\t1700500000\tbbb\ncatalogues-fix\t1700100000\tddd\nfix/failing-tests\t1700200000\teee\n');
    const nodes = [
      { rigName: 'popups-rig', cwd: '/h/mpc/.claude/worktrees/home-screen', sessionStatus: 'running', nodeKind: 'agent' },
      { rigName: 'popups-rig', cwd: '/h/mpc/.claude/worktrees/home-screen/lib', sessionStatus: 'running', nodeKind: 'agent' },
      { rigName: 'popups-rig', cwd: '/h/mpc/.claude/worktrees/home-screen', sessionStatus: 'stopped', nodeKind: 'agent' },
      { rigName: 'popups-rig', cwd: '/h/mpc/.claude/worktrees/home-screen', sessionStatus: 'running', nodeKind: 'infrastructure' },
      { rigName: 'other', cwd: '/h/mpc', sessionStatus: 'stopped', nodeKind: 'agent' },
      { rigName: 'elsewhere', cwd: '/somewhere/else', sessionStatus: 'running', nodeKind: 'agent' },
      { rigName: 'nocwd', sessionStatus: 'running' }];
    const wprds = [p('catalogues', 'Catalogues'), p('pop-ups', 'Pop-ups')];
    const w = workOf({ worktrees: wt, refs, nodes }, wprds, []);
    eq(Object.keys(w).sort(), ['catalogues', 'pop-ups']); // main and fix/failing-tests match nothing
    eq(w['pop-ups'], [{ name: 'feature/pop-ups', ts: 1700500000, sha: 'bbb', path: '/h/mpc/.claude/worktrees/home-screen', rigs: [{ rig: 'popups-rig', agents: 3, running: 2 }] }]);
    eq(w.catalogues[0].path, null); // a branch with no worktree has no rigs
    eq(w.catalogues[0].rigs, []);
    eq(workOf({ worktrees: wt, refs, nodes: null }, wprds, [])['pop-ups'][0].rigs, []); // no rig CLI: no rigs, no error
    eq(prUrl('infinum/flutter-multi-plus-card', 40), 'https://github.com/infinum/flutter-multi-plus-card/pull/40');
    eq(prUrl('evil" onclick="x', 40), null);
    eq(prUrl('a/b', null), null);
    eq(ago(1000, 1000 + 3 * 86400 + 5), '3d ago');
    eq(ago(1000, 1000 + 120), '2m ago');
    const g = { worktrees: wt, refs, nodes };
    out = render({ dir, branch: 'x', gathered: g, now: 1700500000 + 7200 });
    has(out, '<span class="k">Work</span>', 'title="home-screen"', '<span>2h ago</span>', 'class="v mono" title="home-screen">feature/pop-ups<', '<span class="work"><span class="rig">popups-rig</span></span>', '/assure/branch/feature/pop-ups');
    lacks(out, 'PR #');
    eq(out.split('class="rig"').length, 2); // only the PRD with a rig, in its row (not repeated in the Work row)
    has(render({ dir, branch: 'x', gathered: { ...g, nodes: nodes.map((n) => ({ ...n, sessionStatus: 'stopped' })) } }), '<span class="work"><span class="rig off">popups-rig</span>');
    eq(render({ dir, branch: 'x', screen: 'rig', rig: 'popups', gathered: g }).includes('<span class="k">Work'), false); // rig screen unchanged
    const wantW = wants({ dir, branch: 'x', screen: 'project', gathered: g });
    eq(wantW.branches.map((b) => [b.name, b.sha]), [['feature/pop-ups', 'bbb'], ['catalogues-fix', 'ddd']]);
    const prFake = async (body) => {
      const a = body.params?.arguments;
      const reply = (result) => ({ status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result }) });
      if (body.method === 'tools/call' && body.params.name === 'get_check_status') {
        return reply(text({ change: a.head_branch === 'feature/pop-ups' ? { repo: 'infinum/flutter-multi-plus-card', pr_number: 40, state: 'open', display: { label: 'Passed' } } : { repo: 'infinum/flutter-multi-plus-card', pr_number: null, state: 'open', display: { label: 'Not checked' } } }));
      }
      return reply(text({}));
    };
    const withPr = await serverStatus({ slug: 'multipluscard', keys: [], branches: wantW.branches }, prFake);
    eq(withPr.branches['feature/pop-ups'], { conformance: null, pr: 40, state: 'open', repo: 'infinum/flutter-multi-plus-card', label: 'Passed' });
    out = render({ dir, branch: 'x', gathered: g, now: 1700500000, status: withPr });
    has(out, '<a href="https://github.com/infinum/flutter-multi-plus-card/pull/40">PR #40</a>', '/assure/pr/40', 'class="v">Passed<', 'class="v">Not checked<');
    out = render({ dir, branch: 'x', gathered: g, status: { ...withPr, skippedBranches: 3 } });
    has(out, '3 left out');

    const path0 = process.env.PATH; // `rig` (and git) missing: nothing thrown, no rig data
    process.env.PATH = '/nonexistent';
    try { eq(gather(dir).nodes, null); } finally { process.env.PATH = path0; }

    // agent screen: the agent's own branch (a real worktree) picks its PRD only, and shows the PR
    const repo = join(dir, 'repo');
    const g2 = (...a) => { const r = spawnSync('git', ['-c', 'user.email=t@t', '-c', 'user.name=t', '-C', repo, ...a], { encoding: 'utf8' }); if (r.status !== 0) throw new Error(`git ${a.join(' ')}: ${r.stderr}`); };
    mkdirSync(join(repo, '.caliber', 'specs'), { recursive: true });
    for (const f of ['pop-ups.md', 'pop-ups-tech.md', 'catalogues.md']) writeFileSync(join(repo, '.caliber', 'specs', f), readFileSync(join(dir, '.caliber', 'specs', f)));
    writeFileSync(join(repo, 'CLAUDE.md'), readFileSync(join(dir, 'CLAUDE.md')));
    g2('init', '-q', '-b', 'main'); g2('add', '.'); g2('commit', '-q', '-m', 'x'); g2('worktree', 'add', '-q', '-b', 'feature/pop-ups', join(dir, 'wt'));
    const wtBranch = git(join(dir, 'wt'), 'branch', '--show-current');
    eq(wtBranch, 'feature/pop-ups');
    out = render({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'agent', rig: 'team' });
    has(out, 'feature/pop-ups', '<details class="row" open>', 'technical specification');
    lacks(out, 'Matched on'); // the Branch link says it
    lacks(out, '<span class="k">Work');
    eq(out.indexOf('Catalogues') > out.indexOf('<details class="others">'), true); // only in the folded picker
    eq(wants({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'agent', rig: 'team' }).keys, ['pop-ups', 'pop-ups-tech']);
    eq(wants({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'agent', rig: 'team' }).check.branch, 'feature/pop-ups');
    out = render({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'agent', rig: 'team', status: got });
    has(out, '>PR #98</a>', 'class="v">Checked, 2 open findings', 'ACs with open findings');
    has(render({ dir: repo, branch: 'main', screen: 'agent', rig: 'team' }), 'No PRD matches rig <span class="mono">team</span>', 'Catalogues'); // main checkout: no match, compact list
    eq(render({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'project' }).includes('Catalogues'), true); // project keeps all

    // per-AC state, from the write-up: verdict (tile colour), comments (corner), spec level (header), never merged
    writeFileSync(join(dir, '.caliber', 'specs', 'five.md'), `---\nkey: five\nkind: prd\ntitle: Five\nstatus: approved\nversion: 4\nresource: ${R}/five\n---\n${[1, 2, 3, 4, 5, 6].map((n) => `- **AC-${n}** Criterion ${n}.`).join('\n')}\n`);
    const conf = (over = {}, key = 'five') => ({ checks: { conformance: { spec_key: key, min: null, score: 50, head_sha: 'e1ff000', independence: 'reported', state: 'done',
      verdicts: { met: 2, violated: 1, missing: 1, unclear: 1, elsewhere: 1 },
      unmet: [{ id: 'AC-2', status: 'violated', criterion: 'c', note: 'Hard block allows a campaign.' }, { id: 'AC-3', status: 'missing', criterion: 'c', note: 'Not built.' }, { id: 'AC-4', status: 'unclear', criterion: 'c', note: 'Needs a device.' }],
      elsewhere: [{ id: 'AC-5', criterion: 'c', note: 'Done in PR 41.' }],
      not_asked_for: { items: [{ kind: 'new_behaviour', summary: 'Adds a debug overlay', paths: ['lib/secret/debug.dart'] }] }, ...over } } });
    const c1 = conformanceOf(conf());
    eq(c1.verdicts, { met: 2, violated: 1, missing: 1, unclear: 1, elsewhere: 1 });
    eq([c1.usable, c1.min, c1.independence, c1.elsewhere], [true, null, 'reported', [{ id: 'AC-5', note: 'Done in PR 41.' }]]);
    eq(conformanceOf(conf({ elsewhere: ['AC-5'] })).elsewhere, [{ id: 'AC-5', note: '' }]); // id alone is fine
    eq(JSON.stringify(c1).includes('lib/secret'), false);
    eq(conformanceOf({ change: { checks: conf().checks } })?.score, 50); // defensive nesting
    for (const st of ['done', 'low', 'stale', 'waived', 'not_required']) eq(conformanceOf(conf({ state: st })).usable, true);
    for (const st of ['missing', 'other_repository', 'not_applicable', 'not_linked']) eq(conformanceOf(conf({ state: st })).usable, false); // verdicts ignored in these states
    eq(conformanceOf(conf({ state: undefined })).usable, true); // older reply with verdicts and no state
    eq(conformanceOf(conf({ state: undefined, verdicts: undefined })), null);
    eq(conformanceOf(conf({ state: 'missing', verdicts: undefined })).hasVerdicts, false);
    const agent = (conformance, { sha = 'e1ff0000aaaa', acs, specs = {} } = {}) => render({ dir, branch: 'feature/five', screen: 'agent', rig: 'x', status: { specs, check: { label: 'Checked', conformance, sha, acs } } });
    const tile = (o, n, v) => has(o, `class="tile ${v}" data-id="five|AC-${n}"`);
    // five verdicts side by side
    out = agent(c1);
    tile(out, 1, 'met'); tile(out, 2, 'violated'); tile(out, 3, 'missing'); tile(out, 4, 'unclear'); tile(out, 5, 'elsewhere'); tile(out, 6, 'met');
    eq(out.split('Caliber check at e1ff000, done').length, 2); // said once, above the grid
    has(out, '<span class="n">2 met</span> · <span class="n bad">1 violated</span> · <span class="n">1 missing</span> · <span class="n">1 unclear</span> · <span class="n">1 elsewhere</span> · <span class="n">score 50</span>', 'Caliber check at e1ff000, done',
      'green = met; red = violated; grey with red outline = missing; amber hatch = unclear; blue = in another PR', 'Done in PR 41.', 'In another PR', 'Hard block allows a campaign.', 'Needs a device.', 'Out of scope (1): Adds a debug overlay');
    lacks(out, 'reported', 'plain = unknown', 'red dashed outline', 'lib/secret', 'branch moved on', 'differs');
    has(agent(conformanceOf(conf({ independence: 'independent' }))), '· <span class="n">independent</span>');
    // each state
    out = agent(conformanceOf(conf({ state: 'low', min: 80 })));
    has(out, 'below the minimum 80'); tile(out, 2, 'violated');
    out = agent(conformanceOf(conf({ state: 'stale' })));
    has(out, 'stale (from e1ff000)'); tile(out, 2, 'violated');
    out = agent(conformanceOf(conf({ state: 'missing' })));
    has(out, 'Not checked against the spec', 'No per-AC check data'); tile(out, 2, 'none'); lacks(out, 'class="tile violated"');
    out = agent(conformanceOf(conf({ state: 'waived' })));
    has(out, 'Waived, old verdicts from e1ff000'); tile(out, 2, 'violated');
    out = agent(conformanceOf(conf({ state: 'waived', verdicts: undefined })));
    has(out, 'Waived'); tile(out, 2, 'none');
    out = agent(conformanceOf(conf({ state: 'other_repository' })), { acs: { 'AC-2': ['T'] } });
    has(out, 'Checked in another repository'); tile(out, 2, 'none'); lacks(out, 'class="tile probable"');
    out = agent(conformanceOf(conf({ state: 'not_applicable' })));
    has(out, 'No spec to check, nothing per AC'); tile(out, 2, 'none');
    has(agent(conformanceOf(conf({ state: 'not_required' }))), 'not required for merge');
    out = agent(conformanceOf(conf({ state: 'not_linked', spec_key: '' })), { acs: { 'AC-2': ['Overlay does not meet AC-2'] } }); // fallback from a finding title
    has(out, 'No spec linked', 'Worked out from findings', 'red dashed outline = probably violated'); tile(out, 2, 'probable'); tile(out, 1, 'none'); lacks(out, 'class="tile met"');
    // stale head: same colours, marked from <sha7>; count mismatch
    out = agent(c1, { sha: 'ffff0000' });
    has(out, 'from e1ff000, branch moved on'); tile(out, 2, 'violated'); lacks(out, 'class="tile violated stale"', ' stale"');
    has(agent(conformanceOf(conf({ verdicts: { met: 3, violated: 1, missing: 1, unclear: 1, elsewhere: 1 } }))), 'AC list differs from the checked one');
    // another spec's verdicts are not this PRD's
    has(agent(conformanceOf(conf({}, 'catalogues'))), 'No per-AC check data'); 
    // no verdicts: delivery implemented is NOT proof, nothing turns green
    out = agent(null, { specs: { five: { delivery: 'implemented', status: 'approved', version: 4, approved_version: 4 } } });
    for (const n of [1, 2, 3, 4, 5, 6]) tile(out, n, 'none');
    lacks(out, 'class="tile met"', 'class="tile done"');
    out = agent(null, { acs: { 'AC-3': ['Cover problem AC-3'] } });
    tile(out, 3, 'probable'); tile(out, 1, 'none'); has(out, 'Worked out from findings');
    // spec level: superseded status, version vs approved version, delivery labelled as the whole spec
    out = agent(null, { specs: { five: { status: 'superseded', version: 5, approved_version: 4, delivery: 'implemented' } } });
    has(out, 'class="pill p-light">superseded<', 'v5, approved v4', 'title="Delivery (whole spec): implemented"');
    has(agent(null, { specs: { five: { version: 4, approved_version: 4 } } }), 'five v4<');
    // comments: outdated thread marker, resolved only shows nothing on the tile, '+n resolved' in the sheet
    const disc = criterionDiscussion({ threads: [
      { kind: 'criterion', status: 'open', criterion: 'AC-1', outdated: true, comments: [{ author: 'A', body: 'old', created_at: '2026-11-01T00:00:00Z' }] },
      { kind: 'criterion', status: 'open', criterion: 'AC-2', outdated: true, comments: [] }, { kind: 'criterion', status: 'open', criterion: 'AC-2', outdated: false, comments: [] },
      { kind: 'criterion', status: 'resolved', criterion: 'AC-3', comments: [] }, { kind: 'criterion', status: 'resolved', criterion: 'AC-3', comments: [] }] });
    const thr = { threads: [{ kind: 'criterion', status: 'open', criterion: 'AC-1' }, { kind: 'criterion', status: 'open', criterion: 'AC-2' }, { kind: 'criterion', status: 'open', criterion: 'AC-2' }, { kind: 'criterion', status: 'resolved', criterion: 'AC-3' }] };
    out = render({ dir, branch: 'feature/five', screen: 'agent', rig: 'x', status: { specs: {}, threads: { five: criterionThreads(thr) }, discussion: { five: disc }, check: { conformance: null } } });
    has(out, 'data-id="five|AC-1" title="AC-1 · Unknown · 1 open comment (outdated) ·', '<i class="cm old"></i>'); // all outdated: grey marker
    has(out, '<i class="cm">2</i>'); // one live thread among two: normal marker with the count
    lacks(out, 'data-id="five|AC-3" title="AC-3 · Unknown · 1 open'); // resolved only: no marker
    eq(out.includes('<i class="cm"></i><'), false);
    has(out, '"outdated":true', '"resolved":2', 'Corner = open comments (grey: outdated)');
    new Function(/<script>([\s\S]*?)<\/script>/.exec(sheet({ 'k|AC-1': { n: 'AC-1', state: 's', text: 't', subs: [], findings: [], note: '', comments: 1, discussion: disc['AC-1'], link: '' } }))[1]); // sheet script with outdated threads parses
    // project screen: the PRD's branch check supplies the verdicts (Work block); open PR first
    const bst = { branches: { 'feature/pop-ups': { pr: 40, state: 'open', repo: 'a/b', label: 'Passed', conformance: conformanceOf(conf({ head_sha: 'bbb', verdicts: { met: 1, violated: 1, missing: 0, unclear: 0, elsewhere: 1 }, unmet: [{ id: 'AC-2', status: 'violated', note: 'n' }], elsewhere: [{ id: 'AC-81' }] }, 'pop-ups')) } } };
    out = render({ dir, branch: 'x', gathered: g, now: 1700500000, status: bst });
    has(out, 'class="tile violated" data-id="pop-ups|AC-2"', 'class="tile elsewhere" data-id="pop-ups|AC-81"', 'class="tile met" data-id="pop-ups|AC-1"', 'Caliber check at bbb, done');
    lacks(out, ' stale"');
    has(render({ dir, branch: 'x', gathered: g, status: { branches: { 'feature/pop-ups': { ...bst.branches['feature/pop-ups'], conformance: conformanceOf(conf({ head_sha: 'zzz' }, 'pop-ups')) } } } }), 'class="tile met"');
    const viaServer = await serverStatus({ slug: 's', keys: [], branches: [{ name: 'feature/pop-ups', sha: 'bbb', base: 'main' }] }, async (body) => ({ status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result: text({ change: { repo: 'a/b', pr_number: 40, state: 'open', display: { label: 'L' } }, ...conf({ head_sha: 'bbb' }) }) }) }));
    eq(viaServer.branches['feature/pop-ups'].conformance.verdicts.elsewhere, 1);

    // the wash: red when any AC is violated, amber when any is missing or unclear, green when all met, none when unchecked or fallback only
    const washOfC = (v) => washOf({ verdicts: { met: 1, violated: 0, missing: 0, unclear: 0, elsewhere: 0, ...v } });
    eq([washOfC({}), washOfC({ violated: 1 }), washOfC({ missing: 1 }), washOfC({ unclear: 1 }), washOfC({ violated: 1, missing: 1 }), washOfC({ elsewhere: 2 }), washOf(null)], [' w-met', ' w-violated', ' w-partial', ' w-partial', ' w-violated', ' w-met', '']);
    out = render({ dir, branch: 'x', gathered: g, now: 1700500000, status: bst });
    has(out, 'class="row w-violated"'); // pop-ups: its branch check has a violated AC (stale head still tints)
    lacks(render({ dir, branch: 'x' }), 'class="row w-');
    out = agent(null, { acs: { 'AC-3': ['Cover problem AC-3'] } });
    lacks(out, 'class="row w-'); // fallback from findings: plain
    has(agent(c1), 'class="row w-violated" open'); has(agent(conformanceOf(conf({ verdicts: { met: 3, violated: 0, missing: 0, unclear: 0, elsewhere: 3 }, unmet: [], elsewhere: [] }))), 'class="row w-met" open');
    has(agent(conformanceOf(conf({ verdicts: { met: 3, violated: 0, missing: 1, unclear: 0, elsewhere: 0 }, unmet: [{ id: 'AC-3', status: 'missing' }], elsewhere: [] }))), 'class="row w-partial" open');
    has(CSS, 'color-mix(in srgb,var(--wash,transparent) 8%,var(--ground))', '.row.w-blue{--wash:var(--blue)}');
    // no check: washed by delivery (the check wins when there is one)
    const byDelivery = (d, extra = {}) => agent(null, { specs: { five: { status: 'approved', version: 4, approved_version: 4, delivery: d } }, ...extra });
    for (const [d, w] of [['not_started', ''], ['in_progress', ' w-partial'], ['implemented', ' w-blue'], ['deployed', ' w-blue'], ['verified', ' w-met']]) {
      out = byDelivery(d);
      if (w) has(out, `class="row${w}" open`); else lacks(out, 'class="row w-');
    }
    lacks(agent(null), 'class="row w-'); // no delivery known, no check: plain
    has(agent(c1, { specs: { five: { delivery: 'verified' } } }), 'class="row w-violated" open'); // check says violated, delivery says verified: the check wins
    has(agent(conformanceOf(conf({ verdicts: { met: 6, violated: 0, missing: 0, unclear: 0, elsewhere: 0 }, unmet: [], elsewhere: [] })), { specs: { five: { delivery: 'in_progress' } } }), 'class="row w-met" open'); // all met, delivery in progress: the check wins
    has(agent(conformanceOf(conf({ state: 'missing' })), { specs: { five: { delivery: 'implemented' } } }), 'class="row w-blue" open'); // a check with no usable verdicts is no check
    out = render({ dir, branch: 'x', status: { specs: { 'pop-ups': { delivery: 'verified' }, catalogues: { delivery: 'in_progress' } } } });
    has(out, 'class="row w-met"', 'class="row w-partial"');
    // a tech spec's check counts toward its PRD: Caliber checks the PR against the PRD's criteria with spec_key = the tech spec
    const viaTech = (over) => conformanceOf({ ...conf(over, 'five-tech'), spec_set: { key: 'five' } });
    eq(viaTech().set_key, 'five');
    out = agent(viaTech());
    tile(out, 2, 'violated'); tile(out, 1, 'met'); lacks(out, 'No per-AC check data');
    lacks(agent(conformanceOf(conf({}, 'other-tech'))), 'class="tile violated"'); // another PRD's tech spec: not ours
    // a check that judged only some ACs: Caliber names only unmet ones, so the rest are not checked, not met; the row is not green
    const part = conformanceOf(conf({ verdicts: { met: 2, violated: 0, missing: 0, unclear: 0, elsewhere: 0 }, unmet: [], elsewhere: [], score: 100 }));
    out = agent(part, { specs: { five: { delivery: 'implemented' } } });
    lacks(out, 'class="tile met"', 'class="row w-met"'); tile(out, 1, 'none');
    has(out, '6 of 6 not checked (Caliber counts 2 met but does not name them)', 'title="AC-1 · Not checked', 'plain = not checked', 'class="row w-blue" open', '<span class="score"><span class="">2 of 6 met</span></span>');
    // acVerdict: the first check with a real verdict wins, elsewhere only when none has one, a partial check is silent on unlisted ACs
    const full = conformanceOf(conf({ verdicts: { met: 5, violated: 0, missing: 0, unclear: 1, elsewhere: 0 }, unmet: [{ id: 'AC-4', status: 'unclear' }], elsewhere: [] }));
    const later = conformanceOf(conf({ verdicts: { met: 1, violated: 0, missing: 0, unclear: 0, elsewhere: 5 }, unmet: [], elsewhere: [1, 2, 3, 4, 5].map((n) => ({ id: `AC-${n}` })) }));
    eq([1, 4, 6].map((n) => acVerdict(`AC-${n}`, [later, full], 6).v), ['met', 'unclear', 'met']);
    eq(acVerdict('AC-1', [later], 6).v, 'elsewhere'); eq(acVerdict('AC-6', [later], 6).v, 'met'); // 1 met + 5 elsewhere = all 6 judged: the unnamed one is the met one
    eq(acVerdict('AC-6', [part], 6).v, 'unchecked');
    // the project screen reads the deliverable's PRs (merged, branch gone): tiles from their checks, Caliber's coverage in the row
    const dl = (prs, criteria = { met: 5, of: 6, not_met: 0, unclaimed: 0 }) => render({ dir, branch: 'x', status: { specs: { five: { delivery: 'implemented' } }, deliverables: { five: { criteria, prs } } } });
    out = dl([{ pr: 9, repo: 'a/b', state: 'merged', at: '2026-11-02', conformance: later }, { pr: 8, repo: 'a/b', state: 'merged', at: '2026-11-01', conformance: full }]);
    tile(out, 1, 'met'); tile(out, 4, 'unclear'); tile(out, 6, 'met');
    has(out, 'Caliber: 5 of 6 met', '5 met</span> · <span class="n">1 unclear', 'over 2 checks', 'class="row w-partial"');
    // a newer check without verdicts (a spec-sync PR) does not hide an older one
    out = dl([{ pr: 10, repo: 'a/b', state: 'merged', at: '2026-11-09', conformance: conformanceOf(conf({ state: 'not_required', verdicts: undefined })) }, { pr: 8, repo: 'a/b', state: 'merged', at: '2026-11-01', conformance: full }]);
    tile(out, 4, 'unclear');
    // a partial merged check: coverage in the score cell, no green
    out = dl([{ pr: 9, repo: 'a/b', state: 'merged', at: '2026-11-02', conformance: part }], { met: 2, of: 6, not_met: 0, unclaimed: 0 });
    has(out, '<span class="score"><span class="">2 of 6 met</span></span>'); lacks(out, 'class="row w-met"', 'class="tile met"');
    // the row follows Caliber's coverage, not one old check: a violated verdict Caliber no longer counts leaves the row amber
    const viol = conformanceOf(conf({ verdicts: { met: 5, violated: 1, missing: 0, unclear: 0, elsewhere: 0 }, unmet: [{ id: 'AC-2', status: 'violated' }], elsewhere: [] }));
    out = dl([{ pr: 9, repo: 'a/b', state: 'merged', at: '2026-11-02', conformance: viol }], { met: 4, of: 6, not_met: 0, unclaimed: 0 });
    has(out, 'class="row w-partial"', '<span class="score"><span class="">4 of 6 met</span></span>'); tile(out, 2, 'violated');
    out = dl([], { met: 3, of: 6, not_met: 1, unclaimed: 0 }); // coverage with no check the page could read
    has(out, 'class="row w-violated"', '<span class="score"><span class="bad">1 not met · 3 of 6 met</span></span>');
    has(dl([], { met: 6, of: 6, not_met: 0, unclaimed: 0 }), 'class="row w-met"');
    has(dl([], { met: 0, of: 6, not_met: 0, unclaimed: 0 }), 'class="row w-blue"'); // nothing covered and no check: delivery decides
    // deliverableChecks: one get_deliverable per PRD, then the PRs' checks round-robin (open first, newest merged next) under the cap
    const dcCalls = [];
    const fakeTool = async (name, args) => {
      dcCalls.push([name, args]);
      if (name === 'get_deliverable') return { criteria: { met: 1, of: 3 }, tracks: [{ prs: args.key === 'a' ? [1, 2, 3].map((n) => ({ number: n, repo: 'o/r', state: n === 1 ? 'open' : 'merged', merged_at: `2026-11-0${n}`, check: 'passed' })) : [{ number: 7, repo: 'o/r', state: 'merged', merged_at: '2026-10-01' }] }] };
      return { ...conf({}, `${args.pr_number === 7 ? 'b' : 'a'}-tech`), spec_set: { key: args.pr_number === 7 ? 'b' : 'a' } };
    };
    const dc = await deliverableChecks(fakeTool, ['a', 'b']);
    eq(dcCalls.filter((c) => c[0] === 'get_check_status').map((c) => c[1].pr_number), [1, 7, 3, 2]);
    eq([dc.a.criteria, dc.a.prs.map((p) => p.conformance?.set_key), dc.b.prs[0].conformance.spec_key], [{ met: 1, of: 3, not_met: 0, unclaimed: 0 }, ['a', 'a', 'a'], 'b-tech']);
    eq(allowed('tools/call', { name: 'get_deliverable' }), true);
    eq(Object.keys(await deliverableChecks(async () => { throw new Error('x'); }, ['a'])).length, 0); // a failed deliverable is left out
    // the rig and agent screens read the same PR checks: no branch check of their own, the deliverable's PRs colour the tiles
    const rg = (st) => render({ dir, branch: 'feature/five', screen: 'agent', rig: 'x', status: { specs: { five: { delivery: 'implemented' } }, ...st } });
    const prs2 = [{ pr: 9, repo: 'a/b', state: 'merged', at: '2026-11-02', conformance: later }, { pr: 8, repo: 'a/b', state: 'merged', at: '2026-11-01', conformance: full }];
    out = rg({ deliverables: { five: { criteria: { met: 5, of: 6, not_met: 0, unclaimed: 0 }, prs: prs2 } } });
    tile(out, 1, 'met'); tile(out, 4, 'unclear'); tile(out, 6, 'met'); has(out, 'Caliber: 5 of 6 met', 'over 2 checks', 'class="row w-partial" open');
    // the branch's own check goes first (its verdict wins on an AC both name) and its state is the row's, even when coverage says otherwise
    out = rg({ check: { label: 'Checked', conformance: viol, sha: 'e1ff0000aaaa' }, deliverables: { five: { criteria: { met: 5, of: 6, not_met: 0, unclaimed: 0 }, prs: prs2 } } });
    tile(out, 2, 'violated'); tile(out, 4, 'met'); has(out, 'class="row w-violated" open', 'over 3 checks'); // it judged all six: AC-4 met there
    // the same PR as the branch's: counted once
    out = rg({ check: { label: 'Checked', conformance: viol, sha: 'e1ff0000aaaa', pr: 9, repo: 'a/b' }, deliverables: { five: { criteria: { met: 5, of: 6, not_met: 0, unclaimed: 0 }, prs: prs2 } } });
    has(out, 'over 2 checks');
    // coverage that counted nothing (a branch Caliber has not linked: 0 of N) does not override what the checks show
    out = dl([{ pr: 9, repo: 'a/b', state: 'open', at: '2026-11-02', conformance: viol }], { met: 0, of: 6, not_met: 0, unclaimed: 0 });
    has(out, 'class="row w-violated"', '1 violated'); lacks(out, '<span class="">0 of 6 met</span>');
    // Caliber's met count differs from the tiles': said, not hidden
    out = dl([{ pr: 9, repo: 'a/b', state: 'merged', at: '2026-11-02', conformance: full }], { met: 3, of: 6, not_met: 0, unclaimed: 0 });
    has(out, 'The checks here mark 5 met; Caliber counts 3');
    lacks(dl([{ pr: 9, repo: 'a/b', state: 'merged', at: '2026-11-02', conformance: full }], { met: 5, of: 6, not_met: 0, unclaimed: 0 }), 'The checks here mark');
    // the reading view without tiles: docVerdicts works the ACs out the same way; a failure leaves the document as it was
    const dvTool = async (name, args) => (name === 'get_deliverable' ? { criteria: { met: 5, of: 6 }, tracks: [{ prs: [{ number: 9, repo: 'a/b', state: 'merged', merged_at: '2026-11-02' }, { number: 8, repo: 'a/b', state: 'merged', merged_at: '2026-11-01' }] }] }
      : args.pr_number === 9 ? { checks: { conformance: { ...conf().checks.conformance, verdicts: later.verdicts, unmet: [], elsewhere: later.elsewhere } } } : { checks: { conformance: { ...conf().checks.conformance, verdicts: full.verdicts, unmet: full.unmet, elsewhere: [] } } });
    const mfive = load({ dir, branch: 'x' });
    const dvr = await docVerdicts(mfive, 'five', readFileSync(join(dir, '.caliber', 'specs', 'five.md'), 'utf8'), dvTool);
    eq([dvr.verdicts['AC-1'], dvr.verdicts['AC-4'], dvr.verdicts['AC-6'], dvr.checkLine], ['met', 'unclear', 'met', 'Caliber: 5 of 6 met · over 2 checks']);
    eq(await docVerdicts(mfive, 'five', '', async () => { throw new Error('Bearer x'); }), {});
    // serverStatus: the PR lookups are additive; get_deliverable or the PR checks failing (throw, error, HTTP 500) leave the rest as it was
    const ssReply = (body, name, a) => ({ status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result: text(name === 'get_project' ? { specs: [{ key: 'five', kind: 'prd', status: 'approved', delivery_status: 'implemented' }] }
      : name === 'get_check_status' && a.head_branch ? { change: { repo: 'a/b', pr_number: 40, state: 'open', display: { label: 'L' } }, ...conf({}, 'five') }
        : name === 'get_deliverable' ? { criteria: { met: 1, of: 6 }, tracks: [{ prs: [{ number: 9, repo: 'a/b', state: 'merged' }] }] }
          : name === 'get_check_status' ? conf({}, 'five') : name === 'list_findings' ? { findings: [] } : { threads: [] }) }) });
    const ssBase = { slug: 's', keys: ['five'], commentKeys: ['five'], check: { branch: 'feature/five', sha: 'e1ff', base: 'main' }, deliverables: ['five'] };
    const okPost = async (body) => (body.method === 'tools/call' ? ssReply(body, body.params.name, body.params.arguments) : { status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result: {} }) });
    const good = await serverStatus(ssBase, okPost);
    eq([good.deliverables.five.criteria.met, !!good.deliverables.five.prs[0].conformance, good.check.label], [1, true, 'L']);
    const noDel = JSON.stringify({ ...good, deliverables: {}, fetched_at: 0 });
    for (const how of ['throw', 'error', 'http']) {
      const bad = async (body) => {
        const a = body.params?.arguments ?? {};
        if (body.method === 'tools/call' && (body.params.name === 'get_deliverable' || (body.params.name === 'get_check_status' && a.pr_number))) {
          if (how === 'throw') throw new Error('Bearer secret');
          if (how === 'error') return { status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, error: { code: -32602, message: 'bad' } }) };
          return { status: 500, text: 'oops' };
        }
        return okPost(body);
      };
      const r = await serverStatus(ssBase, bad);
      eq(r !== null && JSON.stringify({ ...r, deliverables: {}, fetched_at: 0 }) === noDel, true);
    }
    // the catalog decides the rig's PRD: one only Caliber has is matched, its text fetched (its ACs) and only its PR checks asked for
    const seen = [];
    const cat = await serverStatus({ ...ssBase, deliverables: ['five'], refine: () => ({ deliverables: ['remote-one'], bodies: ['remote-one'] }) },
      async (body) => { if (body.method === 'tools/call') seen.push(`${body.params.name}:${body.params.arguments.key ?? ''}`); return body.params?.name === 'read_spec' ? { status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result: text({ content: '---\nkey: r\n---\n- **AC-1** One.\n' }) }) } : okPost(body); });
    eq([seen.includes('read_spec:remote-one'), seen.includes('get_deliverable:remote-one'), seen.includes('get_deliverable:five'), Object.keys(cat.bodies)], [true, true, false, ['remote-one']]);
    eq(load({ dir, branch: 'x', catalog: [{ key: 'remote-one', kind: 'prd', title: 'Remote one' }], bodies: cat.bodies }).specs.find((x) => x.fm.key === 'remote-one').body, '- **AC-1** One.\n');
    const w2 = wants({ dir, branch: 'feature/zzz', screen: 'rig', rig: 'remote-one' });
    eq(w2.refine([{ key: 'remote-one', kind: 'prd', title: 'Remote one' }]), { deliverables: ['remote-one'], bodies: ['remote-one'] });

    // state in words next to the colour: red rows "N violated\" (score cell, phone meta), amber rows "N missing · M unclear" (no score), green rows the score; blanks, not dashes
    out = render({ dir, branch: 'x', gathered: g, now: 1700500000, status: bst });
    has(out, '<span class="score">50 · <span class="bad">1 violated</span></span>', '<span class="st">· <span class="bad">1 violated</span></span>');
    lacks(out, '>—<', 'nowork');
    out = agent(conformanceOf(conf({ verdicts: { met: 3, violated: 0, missing: 1, unclear: 1, elsewhere: 0 }, unmet: [{ id: 'AC-3', status: 'missing' }, { id: 'AC-4', status: 'unclear' }], elsewhere: [], score: 60 })));
    has(out, '<span class="score"><span class="amb">1 missing · 1 unclear</span></span>', '<span class="st">· <span class="amb">1 missing · 1 unclear</span></span>', '<span class="n">3 met</span> · <span class="n">1 missing</span> · <span class="n">1 unclear</span> · <span class="n">score 60</span>');
    lacks(out, 'violated</span> · <span class="n">1 missing', '0 violated', '0 elsewhere');
    has(agent(conformanceOf(conf({ verdicts: { met: 6, violated: 0, missing: 0, unclear: 0, elsewhere: 0 }, unmet: [], elsewhere: [], score: 100 }))), '<span class="score">100</span>');
    has(CSS, 'padding:0 20px 14px', 'padding:0 20px;background:var(--head)', '@container (min-width:820px)', '.meta .st{display:none}');
    rmSync(join(dir, '.caliber', 'specs', 'five.md'));

    // list: one section per spec status without server data, per delivery status with it; empty sections left out; order; narrow/wide layout
    const secsOf = (o) => [...o.matchAll(/<h2 class="sl"><span>([^<]*)<\/span><span>(\d+)<\/span>/g)].map((m) => `${m[1]}:${m[2]}`);
    out = render({ dir, branch: 'x' });
    eq(secsOf(out), ['draft:1', 'in review:1', 'approved:1']);
    eq(out.indexOf('Q4 cleanup') < out.indexOf('Pop-ups &lt;b&gt;') && out.indexOf('Pop-ups &lt;b&gt;') < out.indexOf('Catalogues'), true); // top to bottom
    eq(out.split('Pop-ups — technical specification').length, 2); // the tech spec is a TECH row inside its PRD, not a row of its own
    lacks(out, 'class="board"', 'class="col"', 'class="col "', 'Board by', '>Open<', 'Delivery:');
    eq(out.split('class="cols"').length, 2); // one column head, under the first group
    has(out, '@container (min-width:820px)', '@container (max-width:819px)', 'border-radius:0');
    const live = { specs: { 'pop-ups': { delivery: 'in_progress' }, catalogues: { delivery: 'implemented' } } };
    out = render({ dir, branch: 'x', status: live });
    eq(secsOf(out), ['not started:1', 'in progress:1', 'implemented:1']); // the brief has no delivery: not started; deployed and verified are empty and skipped
    lacks(out, '<span>deployed</span>', '<span>verified</span>');
    eq(secsOf(render({ dir, branch: 'x', status: { specs: { 'pop-ups': { status: 'weird' } } } })).includes('weird:1'), true); // an unknown status gets a section
    // the row: link on the title only (stretched over the row), chevron folds, no per-row Open link
    has(out, '<a class="t" data-key="pop-ups" href="https://app.caliberhq.io/projects/multipluscard/define/pop-ups">', '<button type="button" class="fold"', '<span class="pill p-done">approved<');
    lacks(render({ dir, branch: 'x' }), '<a class="t" href="javascript');
    const wk = { a: [{ name: 'b1', rigs: [{ running: 1 }] }], b: [{ name: 'b2', rigs: [] }], c: [{ name: 'b3', rigs: [{ running: 0 }] }] };
    const bs = { branches: { b1: { state: 'merged', pr: 1 }, b2: { state: 'open', pr: 2 }, b3: { state: 'open', pr: null } } };
    eq([rank('a', wk, bs), rank('b', wk, bs), rank('c', wk, bs), rank('none', wk, bs)], [2, 1, 0, 0]); // running rig, then open PR
    eq(render({ dir, branch: 'x', screen: 'agent', rig: 'popups' }).includes('class="grp"'), false); // the agent screen is one row, no group heads

    // token file: missing, loose mode, empty, ok
    eq(readToken(join(dir, 'none')), { note: 'missing' });
    writeFileSync(join(dir, 'tok'), ' abc\n', { mode: 0o644 });
    eq(readToken(join(dir, 'tok')), { note: 'perms' });
    chmodSync(join(dir, 'tok'), 0o600);
    eq(readToken(join(dir, 'tok')), { token: 'abc' });
    writeFileSync(join(dir, 'empty'), '\n', { mode: 0o600 });
    eq(readToken(join(dir, 'empty')), { note: 'missing' });
    // one token per project: `slug token` lines, exact slug only; a bare token alone still works for any slug
    const tf = (name, text) => { writeFileSync(join(dir, name), text, { mode: 0o600 }); return join(dir, name); };
    eq(readToken(tf('bare', '# mine\n\nabc\n'), 'any'), { token: 'abc' });
    const multi = tf('multi', '# tokens\r\nalpha tok-a\r\n\r\nbeta tok-b\r\n');
    eq(readToken(multi, 'alpha'), { token: 'tok-a' });
    eq(readToken(multi, 'beta'), { token: 'tok-b' });
    for (const s of ['gamma', 'alph', 'Alpha', 'alpha2', '', null]) eq(readToken(multi, s), { note: 'missing' }); // never another slug's or the first line's
    eq(readToken(tf('spaced', 'abc def\n'), 'abc'), { token: 'def' }); // one line with a space is a slug line, not a bare token
    eq(readToken(tf('spaced2', 'abc def\n'), 'other'), { note: 'missing' });
    eq(readToken(tf('extra', 'alpha tok-a junk\n'), 'alpha'), { note: 'missing' });
    eq(readToken(tf('two-bare', 'tok-a\ntok-b\n'), 'tok-a'), { note: 'missing' }); // two bare lines: neither is used
    // the app's field is one line: `slug:token` pairs separated by spaces
    const one = tf('one', 'alpha:tok-a  beta:tok-b\n');
    eq(readToken(one, 'alpha'), { token: 'tok-a' });
    eq(readToken(one, 'beta'), { token: 'tok-b' });
    for (const s of ['gamma', 'alph', 'Beta', '', null]) eq(readToken(one, s), { note: 'missing' });
    eq(readToken(tf('one-pair', 'alpha:tok-a'), 'alpha'), { token: 'tok-a' }); // a single pair is a pair, not a bare token
    eq(readToken(tf('one-pair2', 'alpha:tok-a'), 'beta'), { note: 'missing' });
    eq(readToken(tf('stray', 'tok-x alpha:tok-a'), 'tok-x'), { note: 'missing' }); // a word without ':' in a pairs line is ignored
    eq(readToken(tf('stray2', 'tok-x alpha:tok-a'), 'alpha'), { token: 'tok-a' });
    eq(readToken(tf('empty-tok', 'alpha: beta:tok-b'), 'alpha'), { note: 'missing' });
    eq(readToken(tf('colons', 'alpha:x:y'), 'alpha'), { token: 'x:y' }); // split at the first ':' only
    eq(readToken(tf('equals', 'alpha:abc== beta:d=e'), 'alpha'), { token: 'abc==' });
    eq(readToken(tf('equals2', 'alpha:abc== beta:d=e'), 'beta'), { token: 'd=e' });
    eq(readToken(tf('no-slug', ':tok-a beta:tok-b'), ''), { note: 'missing' }); // an empty slug never matches
    eq(readToken(tf('no-slug2', ':tok-a'), null), { note: 'missing' }); // and is not a bare token
    eq(readToken(tf('twice', 'alpha:first alpha:second'), 'alpha'), { token: 'first' });
    eq(readToken(tf('other', 'other:TOK'), 'alpha'), { note: 'missing' }); // never sent as a bearer for another slug
    eq(readToken(tf('mixed', 'alpha:tok-a\r\nbeta tok-b\r\n'), 'beta'), { token: 'tok-b' });
    chmodSync(multi, 0o640);
    eq(readToken(multi, 'alpha'), { note: 'perms' }); // mode is checked before the file is read
    chmodSync(multi, 0o600);
    // act uses the same lookup: the right project's token, or NoToken with only 'missing'/'perms'
    const used = [];
    const initPost = async (b) => ({ status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: b.id, result: {} }) });
    await actConnect(multi, 'beta', (tok) => { used.push(tok); return initPost; })(true);
    eq(used, ['tok-b']);
    try { await actConnect(multi, 'gamma', () => initPost)(true); throw new Error('no throw'); } catch (err) {
      eq(err instanceof NoToken && err.note, 'missing');
      eq(/tok-/.test(String(err.message) + String(err.note)), false);
    }
    has(render({ dir, branch: 'x', note: 'missing' }), 'Add a Caliber token in Settings &gt; Plugins &gt; Caliber');
    has(render({ dir, branch: 'x', note: 'perms' }), 'readable by others');
    has(render({ dir, branch: 'x', note: 'unreachable' }), 'Caliber unreachable');
    await docTests(dir, has, lacks, eq);
    await modelTests(eq, has);
    viewTests(eq, has, lacks);
    console.log('caliber self-test ok');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/** The tab's page for the app's environment (PR_SCREEN, PR_CWD/PR_PROJECT, PR_RIG): local specs, then Caliber's data when there is a token. */
async function pageFor(e) {
  // the agent's or the rig's folder (a worktree rig's branch lives there); the project screen's folder otherwise
  const dir = (e.PR_SCREEN === 'project' ? e.PR_PROJECT || e.PR_CWD : e.PR_CWD || e.PR_PROJECT) || process.cwd();
  const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
  const branch = git(top, 'branch', '--show-current');
  const screen = e.PR_SCREEN || 'project';
  const opts = { dir, branch, screen: e.PR_SCREEN, rig: e.PR_RIG };
  const m0 = load(opts);
  if (!m0) return page('<div class="cb"><p class="note">Not a Caliber project</p></div>');
  const t = readToken(process.env.PR_SECRET_FILE, m0.slug);
  const base = git(top, 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD').replace(/^origin\//, '') || 'main';
  const sha = git(top, 'rev-parse', 'HEAD');
  const own = focused(screen) && branch && sha ? { name: branch, branch, base, sha, path: top, rigs: [] } : null;
  const pick = focused(screen)
    ? (catalog) => { const k = load({ ...opts, catalog })?.match?.prd?.fm.key; return k ? [k] : []; }
    : (catalog) => catalog.filter((c) => c.kind === 'prd').map((c) => c.key);
  const [gathered, raw] = await Promise.all([gatherAsync(top), t.token && m0.slug ? fetchProject({ slug: m0.slug, pick, own }, httpPost(t.token)) : null]);
  const m = load({ ...opts, catalog: projectSpecs(raw?.project).catalog }) ?? m0;
  const work = workOf(gathered, m.prds, m.techs);
  const built = buildPage({ raw, m, screen, work, own: own && { ...own, rigs: [] }, note: t.token ? '' : t.note });
  return renderFit(built, { branch, screen, rig: e.PR_RIG ?? '' });
}

/**
 * The page's Pin / Unpin (act 'pin', args {key}; an empty key unpins): on the rig and agent screens only, a PRD of this repo
 * only. Saves it for this rig; the next draw of the tab shows it as the rig's PRD.
 */
export function pinAct(e, args) {
  if (e.PR_SCREEN !== 'rig' && e.PR_SCREEN !== 'agent') throw new CaliberSaid('A PRD is pinned on a rig or an agent');
  const key = args?.key === '' || args?.key == null ? null : typeof args.key === 'string' && /^[\w.-]{1,100}$/.test(args.key) ? args.key : undefined;
  if (key === undefined) throw new CaliberSaid('No PRD given');
  const dir = e.PR_CWD || e.PR_PROJECT || process.cwd();
  const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
  const opts = { dir, branch: git(top, 'branch', '--show-current'), screen: e.PR_SCREEN, rig: e.PR_RIG ?? '', ...(e.pinFile ? { pinFile: e.pinFile } : {}) };
  const m = load(opts);
  if (!m) throw new CaliberSaid('Not a Caliber project');
  if (key && !m.prds.some((p) => p.fm.key === key)) throw new CaliberSaid(`No PRD ${key} here`);
  setPin(opts, key);
  return { key };
}

/** The act path's connection: the token for the repo's own slug (from load(), never from the page's args), or NoToken. */
export const actConnect = (file, slug, postFor) => (comments) => {
  const t = readToken(file, slug);
  if (!t.token) throw new NoToken(t.note);
  return connect(postFor(t.token), slug, comments);
};

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === '--self-test') await selfTest();
  else if (process.argv[2] === 'act') {
    // the page's request (PR_ACTION, PR_ARGS), passed on by the app: JSON on stdout, or a reason on stderr and exit 1
    const e = process.env;
    const dir = (e.PR_SCREEN === 'project' ? e.PR_PROJECT || e.PR_CWD : e.PR_CWD || e.PR_PROJECT) || process.cwd();
    const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
    try {
      const m = load({ dir, branch: git(top, 'branch', '--show-current'), screen: 'project' });
      if (!m) throw new CaliberSaid('Not a Caliber project');
      let args = {};
      try { args = JSON.parse(e.PR_ARGS || '{}'); } catch { throw new CaliberSaid('The request was not readable'); }
      const deadline = AbortSignal.timeout(15_000);
      const connectTo = actConnect(e.PR_SECRET_FILE, m.slug, (token) => httpPost(token, deadline));
      console.log(JSON.stringify(e.PR_ACTION === 'pin' ? pinAct(e, args) : await act(m, e.PR_ACTION, args, connectTo)));
    } catch (err) {
      // Caliber's own words or ours; a transport error's text is never printed, so the token cannot leak
      const why = err instanceof CaliberSaid ? err.message
        : err instanceof NoToken ? (err.note === 'perms' ? 'The Caliber token file is readable by others; run chmod 600 on it' : 'Add a Caliber token in Settings > Plugins > Caliber')
          : /^No spec /.test(err?.message ?? '') ? err.message : 'Caliber unreachable';
      process.stderr.write(`${why}\n`);
      process.exitCode = 1;
    }
  } else console.log(await pageFor(process.env));
}
