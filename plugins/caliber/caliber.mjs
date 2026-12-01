// Caliber tab: what a repo has of its Caliber project, as an HTML page styled like the app.
// Local: the `<!-- caliber:start -->` block in CLAUDE.md / AGENTS.md (or `git config --local caliber.project`) and
// `.caliber/specs/*.md`. Server (only with the plugin secret in PR_SECRET_FILE): read tools, see ALLOWED below.
// Node 22, no dependencies.
//   node caliber.mjs              run as the tab (env PR_SCREEN, PR_CWD, PR_PROJECT, PR_RIG, PR_SECRET_FILE)
//   node caliber.mjs --self-test  check against generated fixtures and recorded replies (no network)
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const PORTAL = 'https://app.caliberhq.io';
const MCP = `${PORTAL}/mcp`;
const BLOCK = /<!--\s*caliber:start[^>]*-->([\s\S]*?)<!--\s*caliber:end\s*-->/;
const STOP = new Set(['app', 'rig', 'feature', 'feat', 'fix', 'the', 'and', 'for', 'of', 'to', 'in', 'a', 'main', 'master', 'wip', 'new', 'v1', 'v2', 'tech', 'technical', 'spec', 'specification']);
const STEPS = ['not_started', 'in_progress', 'implemented', 'deployed', 'verified'];
const MAX_SPECS = 12; // server reads per page, inside the 10 s budget
const MAX_BRANCHES = 6; // branch checks per page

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

const words = (text) => [...new Set(String(text ?? '').toLowerCase().split(/[^a-z0-9]+/).filter((t) => t.length > 1 && !STOP.has(t)))];
/** Same word, or one a plural/short form of the other (catalogue ~ catalogues): a prefix of at least 4 letters, 2 apart at most. */
const similar = (a, b) => a === b || (Math.min(a.length, b.length) >= 4 && Math.abs(a.length - b.length) <= 2 && (a.startsWith(b) || b.startsWith(a)));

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
 * must. → {prd, hits} or {prd: null, tie: [prds]} (empty when nothing matched).
 */
export function matchPrd(prds, techs, { rig, branch }) {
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
  return { prd: null, tie: scored.map((s) => s.prd) };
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
.hd{display:flex;align-items:baseline;justify-content:space-between;gap:16px;padding:0 16px 14px}
.hd h1{font-size:15px;font-weight:600;margin:0}.hd h1 .mono{font-size:13px;font-weight:600;color:var(--muted)}
.hd nav{display:flex;gap:16px;font-size:13px}
.note{margin:0 0 12px;padding:0 16px;color:var(--muted)}
.foot{padding:14px 16px 0;font-size:12px;color:var(--muted);margin:0}
.sl{display:flex;justify-content:space-between;align-items:center;height:32px;margin:0;padding:0 16px;background:var(--head);border-block:1px solid var(--border);
font:600 11px var(--mono);letter-spacing:.8px;text-transform:uppercase;color:var(--muted)}
.grp+.grp{margin-top:18px}
.row{border-bottom:1px solid var(--divider);background:color-mix(in srgb,var(--wash,transparent) 8%,var(--ground))}
.row.w-met{--wash:var(--added)}.row.w-violated{--wash:var(--removed)}.row.w-partial{--wash:var(--amber)}
/* small text on a washed ground: one step stronger, so accent / red / green text stays at 4.5:1 or more (checked on all three washes, both themes) */
.row[class*=" w-"] :is(.meta,.work,.sub,.score,.status){--accent:light-dark(#9E4C16,#D9915B);--removedT:light-dark(#B03A4E,#E3969B);--added:light-dark(#2D7142,#A1C181);--amber:light-dark(#8A6200,#E5C07B)}
.row[class*=" w-"] .cap{--amber:light-dark(#8A6200,#E5C07B)}
.row>summary{position:relative;list-style:none}.row>summary::-webkit-details-marker{display:none}
.main{display:grid;align-items:center;column-gap:12px;min-height:44px;padding:6px 16px 6px 4px;grid-template-columns:28px minmax(0,1fr) auto;grid-template-areas:"fold title status" "fold meta prog" "fold work work"}
.fold{grid-area:fold;position:relative;z-index:1;width:28px;height:28px;display:grid;place-items:center;color:var(--muted);background:none;border:0;padding:0;cursor:pointer;font-size:10px}
button.fold::before{content:"▶"}.row[open]>summary button.fold::before{content:"▼"}
.title{grid-area:title;font-size:14px;font-weight:500;color:var(--ink);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.title a{color:var(--ink)}.title a::after{content:"";position:absolute;inset:0}
.meta{grid-area:meta;font:12px var(--mono);color:var(--muted);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.meta .kind{font-weight:600;letter-spacing:.8px;margin-right:6px;text-transform:uppercase}.meta .cmt{color:var(--accent)}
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
.main{grid-template-columns:28px minmax(0,1fr) 96px 124px 168px 196px;grid-template-areas:"fold title status prog score work" "fold meta status prog score work"}
.status,.prog,.score,.work{align-self:center;grid-row:1 / span 2;margin:0}
.status,.prog{justify-self:start}
.score{display:block;font:12px var(--mono);color:var(--muted)}.score b{color:var(--removedT);font-weight:500}
.work{justify-content:flex-end;text-align:right}.meta .st{display:none}
.cols{display:grid;grid-template-columns:28px minmax(0,1fr) 96px 124px 168px 196px;column-gap:12px;padding:0 16px 0 4px;height:26px;align-items:center;
font:600 11px var(--mono);letter-spacing:.8px;color:var(--muted);text-transform:uppercase;border-bottom:1px solid var(--divider)}
.cols span:first-child{grid-column:2}.cols span:last-child{text-align:right}}
@container (max-width:819px){.cols{display:none}}
.more{padding:0 16px 8px 32px;display:grid;grid-template-columns:minmax(0,1fr)}.crit{min-width:0}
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
#sheet{position:fixed;left:0;right:0;bottom:0;max-height:70vh;overflow:auto;padding:16px;background:var(--ground);border-top:1px solid var(--border);display:none}#sheet.on{display:block}
#sheet h3{margin:0;font:600 14px var(--mono)}#sheet .st{margin:4px 0 10px;font-size:12px;color:var(--muted)}#sheet p{margin:0 0 8px;white-space:pre-wrap}
#sheet ul{margin:0 0 8px;padding-left:18px;color:var(--muted)}#sheet .f{color:var(--amber);font-size:12px;margin:0 0 4px}
#sheet .th{border-left:2px solid var(--border);padding-left:10px;margin:8px 0}#sheet .au{font:600 11px var(--mono);color:var(--muted)}
#sheet button{margin-top:8px;padding:8px 16px;border:1px solid var(--border);background:var(--fill);color:var(--ink);font:600 12px var(--mono);cursor:pointer}
`;

const page = (body) => `<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Caliber</title><style>${CSS}</style></head>
<body>${body}</body></html>
`;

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
export function sheet(data) {
  if (!Object.keys(data).length) return '';
  const json = JSON.stringify(data).replace(/[<>&\u2028\u2029]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
  return `<div id="bd"></div><div id="sheet" role="dialog" aria-modal="true"></div>
<script type="application/json" id="acd">${json}</script>
<script>
(function(){var D=JSON.parse(document.getElementById('acd').textContent),bd=document.getElementById('bd'),sh=document.getElementById('sheet');
function el(t,c,x){var e=document.createElement(t);if(c)e.className=c;if(x!=null)e.textContent=x;return e}
function close(){bd.className='';sh.className='';sh.textContent=''}
function show(id){var d=D[id];if(!d)return;sh.textContent='';sh.appendChild(el('h3','',d.n));sh.appendChild(el('div','st',d.state));sh.appendChild(el('p','',d.text));
if(d.subs.length){var u=el('ul');d.subs.forEach(function(s){u.appendChild(el('li','',s))});sh.appendChild(u)}
if(d.note)sh.appendChild(el('p','',d.note));
d.findings.forEach(function(f){sh.appendChild(el('div','f','Open finding: '+f))});
if(d.comments){var c=el('div','f',d.comments+' open comment'+(d.comments>1?'s':''));if(/^https?:\\/\\//.test(d.link)){var a=el('a','',' Open in Caliber');a.href=d.link;c.appendChild(a)}sh.appendChild(c)}
if(d.discussion){d.discussion.open.forEach(function(t){var b=el('div','th');if(t.outdated)b.appendChild(el('div','au','(outdated)'));t.comments.forEach(function(m){b.appendChild(el('div','au',m.author+(m.at?' · '+m.at:'')));b.appendChild(el('p','',m.body));if(m.more&&/^https?:\\/\\//.test(d.link)){var l=el('a','','more in Caliber');l.href=d.link;b.appendChild(l)}});sh.appendChild(b)});if(d.discussion.resolved)sh.appendChild(el('div','st','+'+d.discussion.resolved+' resolved'))}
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

/** The conformance data for a PRD and the head it should be compared with: the rig/agent branch's check, or on the project screen the PRD's branches' (open PR first, then newest). */
function conformanceFor(prd, status, work, expanded) {
  const key = prd.fm.key;
  const ok = (c) => c && (c.spec_key === key || (!c.spec_key && !c.usable)); // a state with no spec (not_linked, not_applicable) belongs to the one PRD on the rig/agent screen
  if (expanded) return ok(status?.check?.conformance) ? { c: status.check.conformance, sha: status.check.sha } : null;
  const hits = (work ?? []).map((b) => ({ b, r: status?.branches?.[b.name] })).filter((x) => ok(x.r?.conformance) && x.r.conformance.spec_key === key);
  hits.sort((a, b) => (b.r.state === 'open') - (a.r.state === 'open'));
  return hits[0] ? { c: hits[0].r.conformance, sha: hits[0].b.sha } : null;
}
const sameCommit = (a, b) => !a || !b || a.startsWith(b) || b.startsWith(a);

const pill = (status) => { const s = status || 'draft'; return `<span class="pill ${s === 'approved' ? 'p-done' : s === 'in_review' ? 'p-out' : 'p-light'}">${esc(s.replace(/_/g, ' '))}</span>`; };
const nz = (n, w, cls = '') => (n ? `<span class="n${cls ? ` ${cls}` : ''}">${n} ${w}</span>` : '');
/** Non-zero counts only, each item on one line; "reported" is the default and left out, "independent" is said. */
const verdictCountsRow = (c) => [nz(c.verdicts.met, 'met'), nz(c.verdicts.violated, 'violated', 'bad'), nz(c.verdicts.missing, 'missing'), nz(c.verdicts.unclear, 'unclear'), nz(c.verdicts.elsewhere, 'elsewhere'),
  c.score != null && `<span class="n">score ${c.score}</span>`, c.independence && c.independence !== 'reported' && '<span class="n">independent</span>'].filter(Boolean).join(' · ');
/** The check's state in words, for the score cell and the phone's meta line: red when any AC is violated, amber when any is missing or unclear. */
const stateText = (c) => (!c ? null : c.verdicts.violated ? { cls: 'bad', text: `${c.verdicts.violated} violated` } : c.verdicts.missing + c.verdicts.unclear ? { cls: 'amb', text: [c.verdicts.missing && `${c.verdicts.missing} missing`, c.verdicts.unclear && `${c.verdicts.unclear} unclear`].filter(Boolean).join(' · ') } : null);
/** The row's wash, like a terminal's: red when any AC is violated, amber when any is missing or unclear, green when all are met; none when unchecked. */
const washOf = (c) => (!c ? '' : c.verdicts.violated > 0 ? ' w-violated' : c.verdicts.missing + c.verdicts.unclear > 0 ? ' w-partial' : ' w-met');

/**
 * One row per spec (the designer's list): fold, title, key/version/comments, status, delivery, score, rig and PR; unfolded, the TECH,
 * WORK and CHECK rows and the AC grid (verdict = tile colour, comments = corner, spec level = this row). `flat` has no unfolded part.
 */
function rowOf(item, techs, status, data, { expanded = false, flat = false, work = null, slug = null, now, branch = '' } = {}) {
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
  const conf = isPrd ? conformanceFor(item, status, work, expanded) : null;
  const usable = !!conf?.c.usable;
  const noPerAc = !!conf && ['other_repository', 'not_applicable'].includes(conf.c.state);
  const movedOn = usable && !sameCommit(conf.sha, conf.c.head_sha);
  const unmetBy = usable ? Object.fromEntries(conf.c.unmet.map((u) => [u.id, u])) : {};
  const elseBy = usable ? Object.fromEntries(conf.c.elsewhere.map((u) => [u.id, u])) : {};
  const total = usable ? Object.values(conf.c.verdicts).reduce((a, b) => a + b, 0) : 0;
  const verdictOf = (n) => (usable ? (unmetBy[n]?.status ?? (elseBy[n] ? 'elsewhere' : 'met')) : !noPerAc && flagged[n] ? 'probable' : 'none');
  const present = new Set();
  const tiles = acs.map(([n, text, subs]) => {
    const id = `${fm.key}|${n}`;
    const v = verdictOf(n);
    present.add(v);
    const c = status?.threads?.[fm.key]?.[n] ?? 0;
    const disc = status?.discussion?.[fm.key]?.[n] ?? null;
    const old = !!disc?.open.length && disc.open.every((t) => t.outdated);
    const stateText = `${STATE[v]}${usable && movedOn ? `, from ${conf.c.head_sha.slice(0, 7)}` : ''}`;
    data[id] = { n, state: stateText, text, subs, findings: flagged[n] ?? [], note: (unmetBy[n] ?? elseBy[n])?.note ?? '', comments: c, discussion: disc, link: /^https?:\/\//.test(url ?? '') ? url : '' };
    const tip = `${n} · ${stateText}${c ? ` · ${plural(c, 'open comment')}${old ? ' (outdated)' : ''}` : ''} · ${text.length > 120 ? `${text.slice(0, 120)}…` : text}`;
    return `<button type="button" class="tile ${v}" data-id="${esc(id)}" title="${esc(tip)}">${esc(n.slice(3))}${c ? `<i class="cm${old ? ' old' : ''}">${c > 1 ? c : ''}</i>` : ''}</button>`;
  }).join('');
  const source = usable ? sourceLine(conf.c, movedOn) : conf && noPerAc ? sourceLine(conf.c, false) : named.length ? 'Worked out from findings' : 'No per-AC check data';
  const legend = `${esc(source)}. ${[...Object.keys(COLOUR)].filter((k) => present.has(k)).map((k) => COLOUR[k]).join('; ')}.${Object.keys(status?.threads?.[fm.key] ?? {}).length ? ' Corner = open comments (grey: outdated).' : ''}`;

  // unfolded: one left edge, hairlines only
  const techRows = techs.map((t, i) => {
    const s = status?.specs?.[t.fm.key] ?? {};
    const title = t.fm.title || t.fm.key;
    return `<div class="sub"><span class="k">${i ? '' : 'Tech'}</span><span class="v">${link(s.url ?? t.fm.resource, title) || esc(title)}</span><span class="r">${Number.isFinite(s.open_threads) ? `<span>${s.open_threads} open</span>` : ''}${pill(s.status ?? t.fm.status)}</span></div>`;
  }).join('');
  const prLink = prUrl(check?.repo, check?.pr) ? link(prUrl(check.repo, check.pr), `PR #${check.pr}`) : '';
  const checkText = [check?.label && esc(check.label), Number.isFinite(check?.open) && !String(check?.label ?? '').includes(String(check.open)) && plural(check.open, 'open finding')].filter(Boolean).join(' · ');
  const checkRows = expanded
    ? (prLink ? `<div class="sub"><span class="k">Work</span><span class="v mono">${esc(branch)}</span><span class="r">${prLink}</span></div>` : '') + (checkText ? `<div class="sub"><span class="k">Check</span><span class="v">${checkText}</span></div>` : '')
    : workRows(work, status, slug, now);
  const counts = usable && conf ? `<div class="sub"><span class="k">${checkRows.includes('>Check<') ? '' : 'Check'}</span><span class="v wrap">${verdictCountsRow(conf.c)}</span></div>` : '';
  const crit = acs.length ? `<details class="crit"${expanded ? ' open' : ''}><summary>Acceptance criteria (${acs.length})</summary>${conf ? verdictBlock(conf.c, movedOn, usable && total !== acs.length) : ''}${named.length ? `<div class="cap warn">ACs with open findings: ${esc(named.join(', '))}</div>` : ''}<div class="grid">${tiles}</div><div class="legend">${legend}</div></details>` : '';
  const more = flat ? '' : techRows + checkRows + counts + crit;

  const s = st.status ?? fm.status;
  const d = idx > 0 ? idx + 1 : 0;
  const prog = idx >= 0 ? `<span class="prog" title="Delivery (whole spec): ${esc(st.delivery.replace(/_/g, ' '))}"><span class="bar">${STEPS.map((_, i) => `<i${i < d ? ' class="on"' : ''}></i>`).join('')}</span>${d}/${STEPS.length}</span>` : '<span class="prog"></span>';
  const c = usable ? conf.c : null;
  const ss = stateText(c);
  const score = `<span class="score">${ss ? `${ss.cls === 'bad' && c.score != null ? `${c.score} · ` : ''}<span class="${ss.cls}">${ss.text}</span>` : c?.score ?? ''}</span>`;
  const title = fm.title || fm.key;
  const comments = Number.isFinite(st.open_threads) && st.open_threads > 0 ? ` · <span class="cmt">${plural(st.open_threads, 'comment')}</span>` : '';
  const meta = `${isPrd ? '' : `<span class="kind">${esc(String(fm.kind ?? '').replace(/_/g, ' '))}</span>`}${esc(fm.key)}${vtxt ? ` ${esc(vtxt)}` : ''}${comments}${ss ? ` <span class="st">· <span class="${ss.cls}">${ss.text}</span></span>` : ''}`;
  return `<details class="row${washOf(c)}"${expanded ? ' open' : ''}><summary><div class="main">${more ? '<button type="button" class="fold" aria-label="Fold"></button>' : '<span class="fold"></span>'}<span class="title">${link(url, title).replace('<a ', '<a class="t" ') || esc(title)}</span><span class="meta">${meta}</span><span class="status">${pill(s)}</span>${prog}${score}${rowWork(work, status)}</div></summary>${more ? `<div class="more">${more}</div>` : ''}</details>`;
}

/** The fold chevron toggles its row; a click anywhere else on the row follows the title's link (stretched over the row). */
const FOLD = `<script>document.addEventListener('click',function(e){var b=e.target.closest&&e.target.closest('.fold');if(!b)return;e.preventDefault();var d=b.closest('details');if(d)d.open=!d.open})</script>`;

// ---- the Caliber server: read tools only ------------------------------------------------------------------------

/** Everything this file may send. The token can do more than read, so this list is the guard: send() checks it. */
const METHODS = Object.freeze(['initialize', 'notifications/initialized']);
const READ_TOOLS = Object.freeze(['read_spec', 'get_check_status', 'list_findings', 'list_comments']);
export const allowed = (method, params) => METHODS.includes(method) || (method === 'tools/call' && READ_TOOLS.includes(params?.name));
/** The one place a request leaves: refuses anything not allowed. `post(body)` → {status, text}. */
export async function send(post, body) {
  if (!allowed(body.method, body.params)) throw new Error('refused');
  return post(body);
}

/** The token, or {note}: 'missing' (no file, or empty) or 'perms' (group/world readable: not used). */
export function readToken(file = process.env.PR_SECRET_FILE) {
  if (!file) return { note: 'missing' };
  try {
    if (statSync(file).mode & 0o077) return { note: 'perms' };
    const token = readFileSync(file, 'utf8').trim();
    return token ? { token } : { note: 'missing' };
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
export async function serverStatus({ slug, keys, check, branches = [], commentKeys = [] }, post) {
  try {
    let n = 0;
    const rpc = async (method, params, note = false) => {
      const r = await send(post, { jsonrpc: '2.0', ...(note ? {} : { id: ++n }), method, params });
      if (r.status >= 400) throw new Error('http');
      return note ? null : rpcBody(r.text);
    };
    const tool = async (name, args) => toolData(await rpc('tools/call', { name, arguments: { project: slug, ...args } }));
    await rpc('initialize', { protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name: 'pocketrig-caliber', version: '4' } });
    await rpc('notifications/initialized', {}, true);
    const specs = Object.fromEntries((await Promise.all(keys.map(async (k) => [k, specStatus(await tool('read_spec', { key: k }))]))).filter(([, s]) => Object.keys(s).length));
    const replies = await Promise.all(commentKeys.map(async (k) => [k, await tool('list_comments', { key: k, state: 'all' })]));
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
    return { specs, threads, discussion, check: chk, branches: brs, fetched_at: new Date().toISOString().slice(0, 16) + 'Z' };
  } catch { return null; }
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

// ---- the page ---------------------------------------------------------------------------------------------------

/** The rig and agent screens show the one PRD their branch and rig name match; the project screen shows them all. */
const focused = (screen) => screen === 'rig' || screen === 'agent';

/** What the repo has locally, or null when it is not linked to Caliber. `screen` is PR_SCREEN; `rig` the rig's name. */
function load({ dir, branch, screen = 'project', rig = '' }) {
  const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
  const block = ['CLAUDE.md', 'AGENTS.md'].map((f) => join(top, f)).filter(existsSync)
    .map((f) => BLOCK.exec(readFileSync(f, 'utf8'))?.[1]).find(Boolean) ?? null;
  const specDir = join(top, '.caliber', 'specs');
  const specs = existsSync(specDir)
    ? readdirSync(specDir).filter((f) => f.endsWith('.md') && f !== 'index.md').sort().flatMap((f) => {
        const text = readFileSync(join(specDir, f), 'utf8');
        const fm = frontmatter(text);
        return fm ? [{ fm, body: text.replace(/^---[\s\S]*?\r?\n---\r?\n?/, '') }] : [];
      })
    : [];
  if (!block && !git(top, 'config', '--local', 'caliber.project') && !specs.length) return null;
  const prds = specs.filter((s) => s.fm.kind === 'prd');
  const techs = specs.filter((s) => s.fm.kind === 'tech_spec');
  return { top, specs, prds, techs, slug: projectSlug(top, block, specs), match: focused(screen) ? matchPrd(prds, techs, { rig, branch }) : null };
}

/** What to ask the server: the slug, the spec keys shown (capped), how many were left out, and the rig's branch check. */
export function wants(opts) {
  const m = load(opts);
  if (!m?.slug) return null;
  const base = git(m.top, 'symbolic-ref', '--short', 'refs/remotes/origin/HEAD').replace(/^origin\//, '') || 'main';
  const all = Object.values(opts.screen === 'project' && opts.gathered ? workOf(opts.gathered, m.prds, m.techs) : {}).flat().sort((a, b) => b.ts - a.ts).map((b) => ({ name: b.name, sha: b.sha, base }));
  const shown = m.match ? (m.match.prd ? [m.match.prd, ...m.techs.filter((t) => t.fm.parent === m.match.prd.fm.key)] : []) : m.prds.flatMap((p) => [p, ...m.techs.filter((t) => t.fm.parent === p.fm.key)]);
  const keys = shown.map((s) => s.fm.key).filter(Boolean);
  const commentKeys = shown.filter((s) => s.fm.kind === 'prd' && s.fm.key && criteria(s.body).length).map((s) => s.fm.key).slice(0, MAX_SPECS);
  const sha = m.match?.prd ? git(m.top, 'rev-parse', 'HEAD') : '';
  return { slug: m.slug, keys: keys.slice(0, MAX_SPECS), commentKeys, skipped: Math.max(0, keys.length - MAX_SPECS), check: sha && opts.branch ? { branch: opts.branch, sha, base } : null,
    branches: all.slice(0, MAX_BRANCHES), skippedBranches: Math.max(0, all.length - MAX_BRANCHES) };
}

/** The tab's HTML, or null when not linked. `status` is serverStatus's result (plus `skipped`); `note` says why it is absent. */
export function render(opts) {
  const { branch, screen = 'project', rig = '', status = null, note = '' } = opts;
  const m = load(opts);
  if (!m) return null;
  const { slug, specs, prds, techs } = m;
  const techsOf = (p) => techs.filter((t) => t.fm.parent === p.fm.key);
  const others = specs.filter((s) => s.fm.kind !== 'prd' && !(s.fm.kind === 'tech_spec' && prds.some((p) => p.fm.key === s.fm.parent)));

  const data = {};
  const work = screen === 'project' && opts.gathered ? workOf(opts.gathered, prds, techs) : {};
  const now = opts.now;
  const links = slug ? [link(`${PORTAL}/projects/${slug}`, 'Project'), branch && link(`${PORTAL}/projects/${slug}/assure/branch/${encodeURI(branch)}`, `Branch ${branch}`)].filter(Boolean) : [];
  let out = `<div class="hd"><h1>Caliber${slug ? ` · <span class="mono">${esc(slug)}</span>` : ''}</h1><nav>${links.join('')}</nav></div>`;
  if (!slug) out += '<p class="note">Linked to Caliber, but no project slug found in the block or <span class="mono">git config caliber.project</span>.</p>';
  if (!specs.length) out += '<p class="note">No specs in <span class="mono">.caliber/specs/</span> yet. Run <span class="mono">/caliber:setup</span> or <span class="mono">update_specs</span> on the host.</p>';

  const group = (label, rows, head = '') => `<section class="grp"><h2 class="sl"><span>${esc(label)}</span><span>${rows.length}</span></h2>${head}${rows.join('')}</section>`;
  if (focused(screen)) {
    if (m.match.prd) {
      out += `<p class="note">Matched on <span class="mono">${esc(m.match.hits.join(', '))}</span></p>${rowOf(m.match.prd, techsOf(m.match.prd), status, data, { expanded: true, branch })}`;
    } else {
      out += `<p class="note">No PRD matches rig <span class="mono">${esc(rig || 'this rig')}</span>${m.match.tie.length > 1 ? ' clearly' : ''}.</p>`;
      if (prds.length) out += group('PRDs', prds.map((i) => rowOf(i, [], status, data, { flat: true })));
    }
  } else {
    const items = [...prds, ...others];
    const live = items.some((i) => status?.specs?.[i.fm.key]?.delivery);
    const colOf = (i) => (live ? (status.specs[i.fm.key]?.delivery ?? 'not_started') : (status?.specs?.[i.fm.key]?.status ?? i.fm.status) || 'draft');
    const base = live ? STEPS : ['draft', 'in_review', 'approved'];
    const cols = [...base, ...new Set(items.map(colOf).filter((c) => !base.includes(c)))];
    const rowFor = (i) => rowOf(i, i.fm.kind === 'prd' ? techsOf(i) : [], status, data, { work: work[i.fm.key], slug, now, flat: i.fm.kind !== 'prd' });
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
  else if (status?.fetched_at) out += `<p class="foot">Status fetched ${esc(status.fetched_at)}${status.skipped ? `; ${status.skipped} specs left out` : ''}${status.skippedBranches ? `; PR status for ${Object.keys(status.branches ?? {}).length} branches, ${status.skippedBranches} left out` : ''}</p>`;
  return page(`<div class="cb">${out}</div>${sheet(data)}${FOLD}`);
}

// ---- self-test --------------------------------------------------------------------------------------------------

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

  // the allowlist: writes are refused before anything is posted
  let posted = 0;
  const counting = async () => { posted++; return { status: 200, text: '{}' }; };
  for (const name of ['save_spec', 'approve_spec', 'set_delivery_status', 'check', 'add_comment', 'reply_comment', 'resolve_comment']) {
    let refused = false;
    try { await send(counting, { method: 'tools/call', params: { name, arguments: {} } }); } catch { refused = true; }
    if (!refused) throw new Error(`${name} was sent`);
  }
  eq(posted, 0);
  eq(allowed('tools/call', { name: 'read_spec' }), true);
  eq(allowed('resources/read', {}), false);
  try { READ_TOOLS.push('save_spec'); throw new Error('list is not frozen'); } catch (e) { if (e.message === 'list is not frozen') throw e; }

  const dir = mkdtempSync(join(tmpdir(), 'pr-caliber-'));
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
    has(out, 'Matched on', '<details class="row" open>', 'technical specification');
    lacks(out, 'Catalogues');
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'team' });
    has(out, 'No PRD matches rig <span class="mono">team</span>', '<span>PRDs</span>', 'Catalogues');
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
    eq(got.specs['pop-ups'], { status: 'in_review', delivery: 'in_progress', open_threads: 3, version: 3, url: `${R}/pop-ups` });
    eq(got.check, { label: 'Checked, 2 open findings', pr: 98, repo: 'x/y', conformance: null, open: 3, acs: { 'AC-2': ['Overlay text does not meet AC-2'], 'AC-81': ['Overlay text does not meet AC-2'], 'AC-24': ['Other PRD problem AC-24'] }, sha: 'e1ff' });
    eq(got.threads, { 'pop-ups': { 'AC-81': 2, 'AC-2': 1 } });
    eq(calls.filter((c) => c[0] === 'list_comments').length, 1);
    eq(calls.find((c) => c[0] === 'list_comments')[1], { project: 'multipluscard', key: 'pop-ups', state: 'all' }); // open and resolved in one call
    eq(calls.filter(Array.isArray).every((c) => c[1].project === 'multipluscard'), true);
    eq(calls.find((c) => c[0] === 'list_findings')[1], { project: 'multipluscard', pr_number: 98, status: 'counts_as_open', kind: 'code' });
    eq(calls.find((c) => c[0] === 'get_check_status')[1], { project: 'multipluscard', head_branch: 'feature/pop-ups', head_sha: 'e1ff', base_branch: 'main' });
    eq(calls.every((c) => typeof c === 'string' ? ['initialize', 'notifications/initialized'].includes(c) : ['read_spec', 'get_check_status', 'list_findings', 'list_comments'].includes(c[0])), true);
    eq(await serverStatus({ slug: 's', keys: ['x'] }, async () => { throw new Error('Bearer secret-token'); }), null);
    eq(await serverStatus({ slug: 's', keys: ['x'] }, async () => ({ status: 401, text: '' })), null);

    out = render({ dir, branch: 'feature/pop-ups', status: got });
    has(out, 'data-id="pop-ups|AC-81" title="AC-81 · Unknown · 2 open comments ·', '>81<i class="cm">2</i>', '>2<i class="cm"></i>', 'Corner = open comments');
    // comments reach the page only as escaped data inside the sheet blob
    const noBlob = out.replace(/<script type="application\/json"[\s\S]*?<\/script>/, '');
    lacks(noBlob, 'COMMENT-BODY', 'Ana', 'RESOLVED-BODY', 'onerror');
    has(out, 'COMMENT-BODY \\u003c/script\\u003e\\u003cimg', '"author":"Ana","at":"2026-11-29"', '"more":true', '"resolved":1');
    lacks(out, '<img', 'RESOLVED-BODY', 'x'.repeat(1600)); // capped at 1500, resolved bodies not kept
    eq(out.split('</script>').length, 4); // blob, sheet code, fold code
    eq(out.split('id="sheet"').length, 2); // one sheet per page, tiles in several cards each have their own AC
    has(out, 'data-id="pop-ups|AC-1"', 'data-id="catalogues|AC-24"', '"pop-ups|AC-81":{', '"catalogues|AC-24":{');
    has(out, '"comments":2', '"link":"https://app.caliberhq.io/projects/multipluscard/define/pop-ups"');
    eq(wants({ dir, branch: 'x', screen: 'project' }).commentKeys, ['catalogues', 'pop-ups']); // PRDs with ACs, not tech specs
    eq((await serverStatus({ slug: 's', keys: [], commentKeys: ['x'] }, async () => ({ status: 500, text: '' }))), null); // failure: no markers
    eq(render({ dir, branch: 'x', status: null }).includes('class="cm"'), false);

    // pages with the server data (project screen, rig screen) never show spec content, evidence, paths or descriptions
    out = render({ dir, branch: 'feature/pop-ups', status: got });
    has(out, '<span class="cmt">3 comments</span>', 'title="Delivery (whole spec): in progress"', '</span>2/5</span>', '<i class="on"></i>', 'Status fetched');
    lacks(out, 'Delivery: ', '(2 of 5)', '>Open<', 'class="board"', 'Board by');
    out = render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: got });
    has(out, '<span class="k">Check</span><span class="v">Checked, 2 open findings · 3 open findings', 'ACs with open findings: AC-2, AC-81', 'Overlay text does not meet AC-2');
    lacks(out, 'AC-24');
    eq(render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: { ...got, check: { label: 'Checked, 2 open findings', open: 2 } } }).split('2 open findings').length, 2); // said once
    lacks(out, 'SECRET-CONTENT', 'SECRET-NAME', 'EVIDENCE-SNIPPET', 'lib/secret', 'DESCRIPTION-TEXT', 'covered');
    eq(render({ dir, branch: 'x', status: { ...got, skipped: 4 } }).includes('4 specs left out'), true);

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
    has(out, 'Matched on', 'feature/pop-ups', '<details class="row" open>', 'technical specification');
    lacks(out, 'Catalogues', '<span class="k">Work');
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
    has(CSS, 'color-mix(in srgb,var(--wash,transparent) 8%,var(--ground))');
    // state in words next to the colour: red rows "N violated" (score cell, phone meta), amber rows "N missing · M unclear" (no score), green rows the score; blanks, not dashes
    out = render({ dir, branch: 'x', gathered: g, now: 1700500000, status: bst });
    has(out, '<span class="score">50 · <span class="bad">1 violated</span></span>', '<span class="st">· <span class="bad">1 violated</span></span>');
    lacks(out, '>—<', 'nowork');
    out = agent(conformanceOf(conf({ verdicts: { met: 3, violated: 0, missing: 1, unclear: 1, elsewhere: 0 }, unmet: [{ id: 'AC-3', status: 'missing' }, { id: 'AC-4', status: 'unclear' }], elsewhere: [], score: 60 })));
    has(out, '<span class="score"><span class="amb">1 missing · 1 unclear</span></span>', '<span class="st">· <span class="amb">1 missing · 1 unclear</span></span>', '<span class="n">3 met</span> · <span class="n">1 missing</span> · <span class="n">1 unclear</span> · <span class="n">score 60</span>');
    lacks(out, 'violated</span> · <span class="n">1 missing', '0 violated', '0 elsewhere');
    has(agent(conformanceOf(conf({ verdicts: { met: 6, violated: 0, missing: 0, unclear: 0, elsewhere: 0 }, unmet: [], elsewhere: [], score: 100 }))), '<span class="score">100</span>');
    has(CSS, '@container (min-width:820px)', '.meta .st{display:none}');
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
    lacks(out, 'deployed', '>verified<');
    eq(secsOf(render({ dir, branch: 'x', status: { specs: { 'pop-ups': { status: 'weird' } } } })).includes('weird:1'), true); // an unknown status gets a section
    // the row: link on the title only (stretched over the row), chevron folds, no per-row Open link
    has(out, '<a class="t" href="https://app.caliberhq.io/projects/multipluscard/define/pop-ups">', '<button type="button" class="fold"', '<span class="pill p-done">approved<');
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
    has(render({ dir, branch: 'x', note: 'missing' }), 'Add a Caliber token in Settings &gt; Plugins &gt; Caliber');
    has(render({ dir, branch: 'x', note: 'perms' }), 'readable by others');
    has(render({ dir, branch: 'x', note: 'unreachable' }), 'Caliber unreachable');
    console.log('caliber self-test ok');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === '--self-test') await selfTest();
  else {
    const e = process.env;
    // the agent's or the rig's folder (a worktree rig's branch lives there); the project screen's folder otherwise
    const dir = (e.PR_SCREEN === 'project' ? e.PR_PROJECT || e.PR_CWD : e.PR_CWD || e.PR_PROJECT) || process.cwd();
    const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
    const opts = { dir, branch: git(top, 'branch', '--show-current'), screen: e.PR_SCREEN, rig: e.PR_RIG };
    if (e.PR_SCREEN === 'project') opts.gathered = gather(top);
    const t = readToken();
    const w = t.token ? wants(opts) : null;
    const ask = w && (w.keys.length || w.branches.length || w.commentKeys.length);
    const status = ask ? await serverStatus(w, httpPost(t.token)) : null;
    if (status) Object.assign(status, { skipped: w.skipped, skippedBranches: w.skippedBranches });
    const note = t.token ? (ask && !status ? 'unreachable' : '') : t.note;
    console.log(render({ ...opts, status, note }) ?? page('<div class="cb"><p class="note">Not a Caliber project</p></div>'));
  }
}
