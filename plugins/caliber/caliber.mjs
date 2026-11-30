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
const CSS = `
:root{--ink:light-dark(#383A42,#DCE0E5);--ground:light-dark(#FAFAFA,#282C33);--muted:light-dark(#5C6370,#A9AFBC);
--faint:light-dark(#626875,#858B97);--border:light-dark(#DCDCDD,#3B414D);--divider:light-dark(#E8E8E9,#30353E);
--fill:light-dark(#EAEAEB,#2F343E);--accent:light-dark(#B4581E,#D9915B);--added:light-dark(#34804A,#A1C181);
--amber:light-dark(#946A00,#E5C07B);--kill:light-dark(#C62828,#D67A7F);
--sans:Inter,system-ui,-apple-system,"Segoe UI",sans-serif;--mono:"JetBrains Mono",ui-monospace,Menlo,Consolas,monospace}
*{box-sizing:border-box;border-radius:0}
body{margin:0;padding:16px;background:var(--ground);color:var(--ink);font:13px/1.45 var(--sans);-webkit-text-size-adjust:100%}
a{color:var(--accent);text-decoration:none}a:active{text-decoration:underline}
.mono,.key,.chip,.k{font-family:var(--mono)}
.row{display:flex;justify-content:space-between;align-items:center;gap:12px}
.row>*:first-child{min-width:0;overflow-wrap:anywhere}.row>*:last-child{flex:none;text-align:right}
header{margin-bottom:10px}h1{margin:0;font-size:15px;font-weight:600}
.links{display:flex;gap:12px;margin-top:6px;font-size:12px}
h2{margin:14px 0 6px;font:600 11px/1 var(--mono);letter-spacing:.06em;text-transform:uppercase;color:var(--muted)}
.board{display:flex;gap:10px;align-items:flex-start;overflow-x:auto;padding-bottom:6px}
.col{flex:1 1 0;min-width:200px}.col.empty{flex:0 0 auto;min-width:120px}
.ch{display:flex;justify-content:space-between;gap:12px;padding:6px 8px;border:1px solid var(--border);background:var(--fill);font:600 11px var(--mono);text-transform:uppercase;letter-spacing:.04em;color:var(--muted)}
.cs{display:flex;flex-direction:column;gap:8px;margin-top:8px}
.card .row{flex-wrap:wrap}.row>*:last-child{margin-left:auto}.cs .tech .row>span:first-child{white-space:normal}
.tag{font:600 10px var(--mono);text-transform:uppercase;letter-spacing:.04em;color:var(--faint)}
@media (max-width:600px){.col{flex:0 0 280px}.col.empty{flex:0 0 auto}}
.card{border:1px solid var(--border);background:var(--ground);padding:10px}.card.sm{padding:8px 10px}.card.sm .meta{margin-top:2px}
.title{font-weight:600;font-size:14px}
.meta{margin-top:4px;font-size:11px;color:var(--muted);display:flex;flex-wrap:wrap;gap:4px 12px}
.chip{display:inline-block;padding:1px 6px;border:1px solid currentColor;font-size:10px;letter-spacing:.04em;text-transform:uppercase;color:var(--muted)}
.chip.in_review,.chip.in_progress{color:var(--amber)}.chip.approved,.chip.done,.chip.delivered{color:var(--added)}
.steps{display:flex;gap:2px;margin-top:8px}.steps i{flex:1;height:6px;background:var(--fill);border:1px solid var(--border)}.steps i.on{background:var(--added);border-color:var(--added)}
.cap{margin-top:4px;font-size:11px;color:var(--muted)}.cap.warn{color:var(--amber)}
.tech{margin-top:8px;border-top:1px solid var(--divider)}
.tech .row{padding:6px 0 0 10px;font-size:12px}.tech .row>span:first-child{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.tech .row .k{font-size:11px;color:var(--muted);margin-left:8px}
details{margin-top:8px;border-top:1px solid var(--divider);padding-top:6px}
summary{cursor:pointer;font:600 11px var(--mono);color:var(--muted);letter-spacing:.04em;text-transform:uppercase}
.grid{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px}
.tile{position:relative;min-width:40px;height:40px;padding:0 6px;border:1px solid var(--border);background:var(--fill);color:var(--muted);font:600 12px var(--mono);cursor:pointer}
.tile.met{background:var(--added);border-color:var(--added);color:var(--ground)}.tile.violated{background:var(--kill);border-color:var(--kill);color:var(--ground)}
.tile.missing{background:var(--amber);border-color:var(--amber);color:var(--ground)}.tile.unclear{background:repeating-linear-gradient(45deg,transparent 0 6px,color-mix(in srgb,var(--amber) 40%,transparent) 6px 8px),var(--fill);border:2px solid var(--amber);color:var(--ink)}
.tile.stale{opacity:.55}
.tile.done{background:var(--added);border-color:var(--added);color:var(--ground)}.tile.open{background:var(--kill);border-color:var(--kill);color:var(--ground)}
.cm{position:absolute;top:-4px;right:-4px;min-width:10px;height:10px;padding:0 2px;background:var(--accent);border:1px solid var(--ground);color:var(--ground);font:700 8px/8px var(--mono);font-style:normal}
.legend{margin-top:8px;font-size:11px;color:var(--muted)}
#bd{position:fixed;inset:0;background:rgba(0,0,0,.5);display:none}#bd.on{display:block}
#sheet{position:fixed;left:0;right:0;bottom:0;max-height:70vh;overflow:auto;padding:16px;background:var(--ground);border-top:1px solid var(--border);display:none}#sheet.on{display:block}
#sheet h3{margin:0;font:600 14px var(--mono)}#sheet .st{margin:4px 0 10px;font-size:11px;color:var(--muted)}#sheet p{margin:0 0 8px;white-space:pre-wrap}
#sheet ul{margin:0 0 8px;padding-left:18px;color:var(--muted)}#sheet .f{color:var(--amber);font-size:12px;margin:0 0 4px}
#sheet .th{border-left:2px solid var(--border);padding-left:10px;margin:8px 0}#sheet .au{font:600 11px var(--mono);color:var(--muted)}
#sheet button{margin-top:8px;padding:8px 16px;border:1px solid var(--border);background:var(--fill);color:var(--ink);font:600 12px var(--mono);cursor:pointer}
.work{margin-top:8px;border-top:1px solid var(--divider)}.wh{padding-top:6px;font:600 11px var(--mono);color:var(--muted);letter-spacing:.04em;text-transform:uppercase}
.rl{margin-top:6px;font-size:12px}.dot{display:inline-block;width:8px;height:8px;margin-right:6px;background:var(--faint)}.dot.on{background:var(--added)}
.wk{padding-top:6px;font-size:12px}.wk .k{font-size:11px;color:var(--muted);margin-left:8px}.wk .row>span:last-child{display:flex;gap:10px}
.line{padding:6px 0;border-bottom:1px solid var(--divider)}
.note{color:var(--muted);margin:0 0 10px}.foot{margin-top:16px;font-size:11px;color:var(--faint)}
`;

const page = (body) => `<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Caliber</title><style>${CSS}</style></head>
<body>${body}</body></html>
`;

const chip = (status) => (status ? `<span class="chip ${esc(status.replace(/\W/g, '_'))}">${esc(status.replace(/_/g, ' '))}</span>` : '');
const DONE = ['implemented', 'deployed', 'verified'];
const STATE = { open: 'Not implemented (open finding)', done: 'Implemented', none: 'Not started or unknown', met: 'Met', violated: 'Violated', missing: 'Missing', unclear: 'Unclear' };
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

/** The rigs working on a PRD, one line each under its title: state dot, rig, "2 of 3 running" (or stopped), branch, PR. */
function rigLines(work, status) {
  const lines = (work ?? []).flatMap((b) => b.rigs.map((r) => {
    const pr = status?.branches?.[b.name];
    const url = prUrl(pr?.repo, pr?.pr);
    return `<div class="row rl"><span><i class="dot${r.running ? ' on' : ''}"></i><span class="mono">${esc(r.rig)}</span> · ${r.running ? `${r.running} of ${r.agents} running` : 'stopped'} · <span class="key">${esc(b.name)}</span></span><span>${url ? link(url, `PR #${pr.pr}`) : ''}</span></div>`;
  }));
  return lines.slice(0, 3).join('');
}

/** The Work block of one PRD: its branches with worktree, age, PR and check (when fetched), Caliber link, and rigs. */
function workBlock(work, status, slug, now) {
  if (!work?.length) return '';
  const rows = work.map((b) => {
    const pr = status?.branches?.[b.name];
    const url = prUrl(pr?.repo, pr?.pr);
    const assure = slug ? link(`${PORTAL}/projects/${slug}/assure/${pr?.pr ? `pr/${pr.pr}` : `branch/${encodeURI(b.name)}`}`, 'Caliber') : '';
    const where = [b.path && basename(b.path), ago(b.ts, now)].filter(Boolean).join(' · ');
    const check = pr?.label ? `<div class="cap">Check: ${esc(pr.label)}${pr.state ? ` · ${esc(pr.state)}` : ''}</div>` : '';
    return `<div class="wk"><div class="row"><span><span class="key">${esc(b.name)}</span><span class="k">${esc(where)}</span></span><span>${url ? link(url, `PR #${pr.pr}`) : ''}${assure}</span></div>${check}</div>`;
  }).join('');
  return `<div class="work"><div class="wh">Work</div>${rows}</div>`;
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
if(d.discussion){d.discussion.open.forEach(function(t){var b=el('div','th');t.comments.forEach(function(m){b.appendChild(el('div','au',m.author+(m.at?' · '+m.at:'')));b.appendChild(el('p','',m.body));if(m.more&&/^https?:\\/\\//.test(d.link)){var l=el('a','','more in Caliber');l.href=d.link;b.appendChild(l)}});sh.appendChild(b)});if(d.discussion.resolved)sh.appendChild(el('div','st','+'+d.discussion.resolved+' resolved'))}
var b=el('button','','Close');b.type='button';b.onclick=close;sh.appendChild(b);bd.className='on';sh.className='on'}
document.addEventListener('click',function(e){var t=e.target.closest&&e.target.closest('.tile');if(t)show(t.getAttribute('data-id'));else if(e.target===bd)close()});
document.addEventListener('keydown',function(e){if(e.key==='Escape')close()})})();
</script>`;
}

/** The verdict counts above the grid, the stale and count-mismatch notes, and the out-of-scope line. */
const verdictCounts = (c) => `<div class="cap">${c.verdicts.met} met · ${c.verdicts.violated} violated · ${c.verdicts.missing} missing · ${c.verdicts.unclear} unclear${c.score != null ? ` · score ${c.score}` : ''}</div>`;
function verdictBlock(c, stale, mismatch, counts = true) {
  return (counts ? verdictCounts(c) : '')
    + (stale ? `<div class="cap warn">Checked at ${esc(c.head_sha.slice(0, 7))}, branch moved on</div>` : '')
    + (mismatch ? '<div class="cap warn">AC list differs from the checked one</div>' : '')
    + (c.outOfScope.length ? `<div class="cap">Out of scope (${c.outOfScope.length}): ${esc(c.outOfScope.join('; '))}</div>` : '');
}

/** One PRD: title, status, Open, meta, delivery bar, check, tech specs, ACs (those with open findings flagged). */
/** The conformance verdicts for a PRD and the branch head they should be compared with: the rig/agent branch's check, or on the project screen the PRD's branches' (open PR first, then newest). */
function conformanceFor(prd, status, work, expanded) {
  const key = prd.fm.key;
  if (expanded) return status?.check?.conformance?.spec_key === key ? { c: status.check.conformance, sha: status.check.sha } : null;
  const hits = (work ?? []).map((b) => ({ b, r: status?.branches?.[b.name] })).filter((x) => x.r?.conformance?.spec_key === key);
  hits.sort((a, b) => (b.r.state === 'open') - (a.r.state === 'open'));
  return hits[0] ? { c: hits[0].r.conformance, sha: hits[0].b.sha } : null;
}
const sameCommit = (a, b) => !a || !b || a.startsWith(b) || b.startsWith(a);

function card(prd, techs, status, data, { expanded = false, work = null, slug = null, now } = {}) {
  const { fm, body } = prd;
  const st = status?.specs?.[fm.key] ?? {};
  const check = expanded ? status?.check : null;
  const acs = criteria(body);
  const flagged = check?.acs ?? {};
  const meta = [fm.key && `<span class="key">${esc(fm.key)}</span>`, fm.version && `<span>v${esc(fm.version)}</span>`,
    Number.isFinite(st.open_threads) && `<span>${plural(st.open_threads, 'open comment')}</span>`,
    prUrl(check?.repo, check?.pr) && `<span>${link(prUrl(check.repo, check.pr), `PR #${check.pr}`)}</span>`,
    check?.label && `<span>Check: ${esc(check.label)}</span>`,
    Number.isFinite(check?.open) && !String(check.label ?? '').includes(String(check.open)) && `<span>${plural(check.open, 'open finding')}</span>`].filter(Boolean).join('');
  const idx = STEPS.indexOf(st.delivery);
  const named = acs.map((a) => a[0]).filter((n) => flagged[n]);
  const techRows = techs.map((t) => {
    const s = status?.specs?.[t.fm.key] ?? {};
    return `<div class="row"><span>${esc(t.fm.title || t.fm.key)}<span class="k">${esc(t.fm.key)}${Number.isFinite(s.open_threads) ? ` · ${s.open_threads} open` : ''}</span></span><span>${chip(s.status ?? t.fm.status)} ${link(s.url ?? t.fm.resource, 'Open')}</span></div>`;
  }).join('');
  const conf = conformanceFor(prd, status, work, expanded);
  const stale = !!conf && !sameCommit(conf.sha, conf.c.head_sha);
  const verdict = conf ? Object.fromEntries(conf.c.unmet.map((u) => [u.id, u])) : {};
  const total = conf ? Object.values(conf.c.verdicts).reduce((a, b) => a + b, 0) : 0;
  const state = (n) => (conf ? (verdict[n]?.status ?? 'met') : flagged[n] ? 'open' : DONE.includes(st.delivery) ? 'done' : 'none');
  const tiles = acs.map(([n, text, subs]) => {
    const id = `${fm.key}|${n}`;
    const c = status?.threads?.[fm.key]?.[n] ?? 0;
    data[id] = { n, state: STATE[state(n)], text, subs, findings: flagged[n] ?? [], note: verdict[n]?.note ?? '', comments: c, discussion: status?.discussion?.[fm.key]?.[n] ?? null, link: /^https?:\/\//.test(st.url ?? fm.resource ?? '') ? (st.url ?? fm.resource) : '' };
    const tip = `${n} · ${STATE[state(n)]}${c ? ` · ${plural(c, 'open comment')}` : ''} · ${text.length > 120 ? `${text.slice(0, 120)}…` : text}`;
    return `<button type="button" class="tile ${state(n)}${stale ? ' stale' : ''}" data-id="${esc(id)}" title="${esc(tip)}">${esc(n.slice(3))}${c ? `<i class="cm">${c > 1 ? c : ''}</i>` : ''}</button>`;
  }).join('');
  return `<section class="card">
<div class="row"><span class="title">${esc(fm.title || fm.key)}</span><span>${chip(st.status ?? fm.status)} ${link(st.url ?? fm.resource, 'Open')}</span></div>
${rigLines(work, status)}
<div class="meta">${meta}</div>
${idx >= 0 ? `<div class="steps">${STEPS.map((_, i) => `<i${idx > 0 && i <= idx ? ' class="on"' : ''}></i>`).join('')}</div><div class="cap">Delivery: ${esc(st.delivery.replace(/_/g, ' '))}${idx > 0 ? ` (${idx + 1} of ${STEPS.length})` : ''}</div>` : ''}
${conf && !expanded ? verdictCounts(conf.c) : ''}
${named.length ? `<div class="cap warn">ACs with open findings: ${esc(named.join(', '))}</div>` : ''}
${techs.length ? `<div class="tech">${techRows}</div>` : ''}
${workBlock(work, status, slug, now)}
${acs.length ? `<details${expanded ? ' open' : ''}><summary>Acceptance criteria (${acs.length})</summary>${conf ? verdictBlock(conf.c, stale, total !== acs.length, expanded) : ''}<div class="grid">${tiles}</div><div class="legend">${conf ? `From Caliber's check at ${esc(conf.c.head_sha.slice(0, 7) || 'an unknown commit')}: green = met, red = violated, amber = missing, hatched = unclear.` : 'Derived (no check verdicts): red = named in an open conformance finding; green = delivery implemented or later, none open; grey = not started or unknown.'} ${Object.keys(status?.threads?.[fm.key] ?? {}).length ? 'Orange corner = open comments.' : ''}</div></details>` : ''}
</section>`;
}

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
      d.open.push({ comments: (Array.isArray(t.comments) ? t.comments : []).slice(0, 20).map((c) => ({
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
  if (typeof d?.url === 'string') out.url = d.url;
  return out;
}

/**
 * Caliber's per-AC verdicts from a get_check_status reply (`checks.conformance`, looked for beside `change` too), or null
 * without verdicts (not_linked). Keeps ids, statuses, short notes, scores and out-of-scope summaries; never paths.
 */
export function conformanceOf(reply) {
  const c = reply?.checks?.conformance ?? reply?.change?.checks?.conformance ?? reply?.conformance;
  const v = c?.verdicts;
  if (!v || typeof v !== 'object' || c.state === 'not_linked') return null;
  const n = (x) => (Number.isInteger(x) ? x : 0);
  return {
    spec_key: typeof c.spec_key === 'string' ? c.spec_key : '',
    score: Number.isFinite(c.score) ? c.score : null,
    head_sha: typeof c.head_sha === 'string' ? c.head_sha : '',
    verdicts: { met: n(v.met), violated: n(v.violated), missing: n(v.missing), unclear: n(v.unclear) },
    unmet: (Array.isArray(c.unmet) ? c.unmet : []).filter((u) => /^AC-\d+$/.test(u?.id ?? ''))
      .map((u) => ({ id: u.id, status: ['violated', 'missing', 'unclear'].includes(u.status) ? u.status : 'unclear', note: typeof u.note === 'string' ? u.note.slice(0, 400) : '' })),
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
    const replies = await Promise.all(commentKeys.map(async (k) => [k, await tool('list_comments', { key: k })]));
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
  let out = `<header><h1>Caliber${slug ? ` · <span class="mono">${esc(slug)}</span>` : ''}</h1>${links.length ? `<div class="links">${links.join('')}</div>` : ''}</header>`;
  if (!slug) out += '<p class="note">Linked to Caliber, but no project slug found in the block or <span class="mono">git config caliber.project</span>.</p>';
  if (!specs.length) out += '<p class="note">No specs in <span class="mono">.caliber/specs/</span> yet. Run <span class="mono">/caliber:setup</span> or <span class="mono">update_specs</span> on the host.</p>';

  const compact = (list) => list.map((s) => `<div class="line row"><span>${esc(s.fm.title || s.fm.key)}<span class="k" style="margin-left:8px;color:var(--muted)">${esc(s.fm.key)}</span></span><span>${chip(s.fm.status)} ${link(s.fm.resource, 'Open')}</span></div>`).join('');
  const smallCard = (s) => `<section class="card sm"><div class="row"><span class="title" style="font-size:13px">${esc(s.fm.title || s.fm.key)}</span><span>${chip(s.fm.status)} ${link(s.fm.resource, 'Open')}</span></div><div class="meta"><span class="tag">${esc(String(s.fm.kind ?? '').replace(/_/g, ' '))}</span><span class="key">${esc(s.fm.key)}</span>${s.fm.version ? `<span>v${esc(s.fm.version)}</span>` : ''}</div></section>`;
  if (focused(screen)) {
    if (m.match.prd) {
      out += `<p class="note">Matched on <span class="mono">${esc(m.match.hits.join(', '))}</span></p>${card(m.match.prd, techsOf(m.match.prd), status, data, { expanded: true })}`;
    } else {
      out += `<p class="note">No PRD matches rig <span class="mono">${esc(rig || 'this rig')}</span>${m.match.tie.length > 1 ? ' clearly' : ''}.</p>`;
      if (prds.length) out += `<h2>PRDs</h2>${compact(prds)}`;
    }
  } else {
    const items = [...prds, ...others];
    const live = items.some((i) => status?.specs?.[i.fm.key]?.delivery);
    const colOf = (i) => (live ? (status.specs[i.fm.key]?.delivery ?? 'not_started') : (status?.specs?.[i.fm.key]?.status ?? i.fm.status) || 'draft');
    const base = live ? STEPS : ['draft', 'in_review', 'approved'];
    const cols = [...base, ...new Set(items.map(colOf).filter((c) => !base.includes(c)))];
    const cardOf = (i) => (i.fm.kind === 'prd' ? card(i, techsOf(i), status, data, { work: work[i.fm.key], slug, now }) : smallCard(i));
    out += `<p class="note">Board by ${live ? 'delivery status' : 'spec status'}</p><div class="board">${cols.map((c) => {
      const mine = items.filter((i) => colOf(i) === c).sort((x, y) => rank(y.fm.key, work, status) - rank(x.fm.key, work, status) || String(x.fm.title || x.fm.key).localeCompare(String(y.fm.title || y.fm.key)));
      return `<div class="col${mine.length ? '' : ' empty'}"><div class="ch"><span>${esc(c.replace(/_/g, ' '))}</span><span>${mine.length}</span></div>${mine.length ? `<div class="cs">${mine.map(cardOf).join('')}</div>` : ''}</div>`;
    }).join('')}</div>`;
  }
  const notes = { missing: 'Add a Caliber token in Settings &gt; Plugins &gt; Caliber',
    perms: 'Caliber token file is readable by others, so it is not used. Run chmod 600 on it',
    unreachable: 'Caliber unreachable' };
  if (notes[note]) out += `<p class="foot">${notes[note]}</p>`;
  else if (status?.fetched_at) out += `<p class="foot">Status fetched ${esc(status.fetched_at)}${status.skipped ? `; ${status.skipped} specs left out` : ''}${status.skippedBranches ? `; PR status for ${Object.keys(status.branches ?? {}).length} branches, ${status.skippedBranches} left out` : ''}</p>`;
  return page(out + sheet(data));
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
    has(out, '· <span class="mono">multipluscard</span>', '/projects/multipluscard/assure/branch/feature/pop-ups', 'Pop-ups &lt;b&gt;x&lt;/b&gt;', 'class="chip in_review"',
      'Pop-ups — technical specification', 'class="tag">brief<', 'Q4 cleanup', 'It can be &lt;dismissed&gt; &amp; more:', 'sub item', '<details><summary>');
    lacks(out, '<b>x</b>', 'AC-9', 'javascript:', 'class="cm"', 'Orange corner', 'class="steps"', 'Status fetched', 'covered');
    eq(out.indexOf('pop-ups|AC-81') > out.indexOf('pop-ups|AC-2'), true);
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'popups' });
    has(out, 'Matched on', '<details open>', 'technical specification');
    lacks(out, 'Catalogues');
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'team' });
    has(out, 'No PRD matches rig <span class="mono">team</span>', '<h2>PRDs</h2>', 'Catalogues');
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
    eq(got.specs['pop-ups'], { status: 'in_review', delivery: 'in_progress', open_threads: 3, url: `${R}/pop-ups` });
    eq(got.check, { label: 'Checked, 2 open findings', pr: 98, repo: 'x/y', conformance: null, open: 3, acs: { 'AC-2': ['Overlay text does not meet AC-2'], 'AC-81': ['Overlay text does not meet AC-2'], 'AC-24': ['Other PRD problem AC-24'] }, sha: 'e1ff' });
    eq(got.threads, { 'pop-ups': { 'AC-81': 2, 'AC-2': 1 } });
    eq(calls.filter((c) => c[0] === 'list_comments').length, 1);
    eq(calls.filter(Array.isArray).every((c) => c[1].project === 'multipluscard'), true);
    eq(calls.find((c) => c[0] === 'list_findings')[1], { project: 'multipluscard', pr_number: 98, status: 'counts_as_open', kind: 'code' });
    eq(calls.find((c) => c[0] === 'get_check_status')[1], { project: 'multipluscard', head_branch: 'feature/pop-ups', head_sha: 'e1ff', base_branch: 'main' });
    eq(calls.every((c) => typeof c === 'string' ? ['initialize', 'notifications/initialized'].includes(c) : ['read_spec', 'get_check_status', 'list_findings', 'list_comments'].includes(c[0])), true);
    eq(await serverStatus({ slug: 's', keys: ['x'] }, async () => { throw new Error('Bearer secret-token'); }), null);
    eq(await serverStatus({ slug: 's', keys: ['x'] }, async () => ({ status: 401, text: '' })), null);

    out = render({ dir, branch: 'feature/pop-ups', status: got });
    has(out, 'data-id="pop-ups|AC-81" title="AC-81 · Not started or unknown · 2 open comments ·', '>81<i class="cm">2</i>', '>2<i class="cm"></i>', 'Orange corner');
    // comments reach the page only as escaped data inside the sheet blob
    const noBlob = out.replace(/<script type="application\/json"[\s\S]*?<\/script>/, '');
    lacks(noBlob, 'COMMENT-BODY', 'Ana', 'RESOLVED-BODY', 'onerror');
    has(out, 'COMMENT-BODY \\u003c/script\\u003e\\u003cimg', '"author":"Ana","at":"2026-11-29"', '"more":true', '"resolved":1');
    lacks(out, '<img', 'RESOLVED-BODY', 'x'.repeat(1600)); // capped at 1500, resolved bodies not kept
    eq(out.split('</script>').length, 3);
    eq(out.split('id="sheet"').length, 2); // one sheet per page, tiles in several cards each have their own AC
    has(out, 'data-id="pop-ups|AC-1"', 'data-id="catalogues|AC-24"', '"pop-ups|AC-81":{', '"catalogues|AC-24":{');
    has(out, '"comments":2', '"link":"https://app.caliberhq.io/projects/multipluscard/define/pop-ups"');
    eq(wants({ dir, branch: 'x', screen: 'project' }).commentKeys, ['catalogues', 'pop-ups']); // PRDs with ACs, not tech specs
    eq((await serverStatus({ slug: 's', keys: [], commentKeys: ['x'] }, async () => ({ status: 500, text: '' }))), null); // failure: no markers
    eq(render({ dir, branch: 'x', status: null }).includes('class="cm"'), false);

    // pages with the server data (project screen, rig screen) never show spec content, evidence, paths or descriptions
    out = render({ dir, branch: 'feature/pop-ups', status: got });
    has(out, '3 open comments', 'Delivery: in progress (2 of 5)', 'class="steps"', '<i class="on"></i>', 'Status fetched');
    out = render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: got });
    has(out, 'Check: Checked, 2 open findings', '3 open findings', 'ACs with open findings: AC-2, AC-81', 'Overlay text does not meet AC-2');
    lacks(out, 'AC-24');
    eq(render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: { ...got, check: { label: 'Checked, 2 open findings', open: 2 } } }).split('2 open findings').length, 2); // said once
    lacks(out, 'SECRET-CONTENT', 'SECRET-NAME', 'EVIDENCE-SNIPPET', 'lib/secret', 'DESCRIPTION-TEXT', 'covered');
    eq(render({ dir, branch: 'x', status: { ...got, skipped: 4 } }).includes('4 specs left out'), true);

    // AC tile states and the sheet (escaping)
    out = render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: got });
    has(out, 'class="tile open" data-id="pop-ups|AC-2"', 'class="tile open" data-id="pop-ups|AC-81"', 'class="tile none" data-id="pop-ups|AC-1"'); // finding → red; in_progress → grey
    has(out, 'title="AC-2 · Not implemented (open finding) · 1 open comment · It can be &lt;dismissed&gt; &amp; more:"');
    const done = { specs: { 'pop-ups': { delivery: 'implemented' } }, check: { open: 1, acs: { 'AC-2': ['T'] } } };
    out = render({ dir, branch: 'feature/pop-ups', screen: 'rig', rig: 'x', status: done });
    has(out, 'class="tile done" data-id="pop-ups|AC-1"', 'class="tile open" data-id="pop-ups|AC-2"');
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
    has(out, 'class="wh">Work', 'feature/pop-ups', 'home-screen · 2h ago', '<span class="mono">popups-rig</span> · 2 of 3 running', 'class="dot on"', '/assure/branch/feature/pop-ups');
    lacks(out, 'PR #');
    eq(out.split('class="row rl"').length, 2); // only the PRD with a rig gets a rig line
    has(render({ dir, branch: 'x', gathered: { ...g, nodes: nodes.map((n) => ({ ...n, sessionStatus: 'stopped' })) } }), '<span class="mono">popups-rig</span> · stopped', '<i class="dot"></i>');
    eq(render({ dir, branch: 'x', screen: 'rig', rig: 'popups', gathered: g }).includes('class="wh"'), false); // rig screen unchanged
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
    has(out, '<a href="https://github.com/infinum/flutter-multi-plus-card/pull/40">PR #40</a>', '/assure/pr/40', 'Check: Passed · open', 'Check: Not checked');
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
    has(out, 'Matched on', 'feature/pop-ups', '<details open>', 'technical specification');
    lacks(out, 'Catalogues', 'class="wh"');
    eq(wants({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'agent', rig: 'team' }).keys, ['pop-ups', 'pop-ups-tech']);
    eq(wants({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'agent', rig: 'team' }).check.branch, 'feature/pop-ups');
    out = render({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'agent', rig: 'team', status: got });
    has(out, '>PR #98</a>', 'Check: Checked, 2 open findings', 'ACs with open findings');
    has(render({ dir: repo, branch: 'main', screen: 'agent', rig: 'team' }), 'No PRD matches rig <span class="mono">team</span>', 'Catalogues'); // main checkout: no match, compact list
    eq(render({ dir: join(dir, 'wt'), branch: wtBranch, screen: 'project' }).includes('Catalogues'), true); // project keeps all

    // per-AC verdicts from get_check_status checks.conformance (recorded shape)
    const conf = (over = {}) => ({ checks: { conformance: { spec_key: 'pop-ups', score: 75, head_sha: 'e1ff000', independence: 'reported', state: 'not_required',
      verdicts: { met: 1, violated: 1, missing: 1, unclear: 0 },
      unmet: [{ id: 'AC-2', status: 'violated', criterion: 'Each surface…', note: 'Hard block allows a campaign.' }, { id: 'AC-81', status: 'missing', criterion: 'x', note: 'No exit path.' }],
      not_asked_for: { items: [{ kind: 'new_behaviour', summary: 'Adds a debug overlay', paths: ['lib/secret/debug.dart'] }] }, ...over } } });
    const c1 = conformanceOf(conf());
    eq(c1.verdicts, { met: 1, violated: 1, missing: 1, unclear: 0 });
    eq(c1.outOfScope, ['Adds a debug overlay']);
    eq(JSON.stringify(c1).includes('lib/secret'), false);
    eq(conformanceOf({ change: { checks: conf().checks } })?.score, 75); // defensive nesting
    eq(conformanceOf(conf({ state: 'not_linked' })), null);
    eq(conformanceOf(conf({ verdicts: undefined })), null);
    const agent = (conformance, sha = 'e1ff0000aaaa') => render({ dir, branch: 'feature/pop-ups', screen: 'agent', rig: 'x', status: { specs: {}, check: { label: 'Checked', conformance, sha } } });
    out = agent(c1);
    has(out, 'class="tile met" data-id="pop-ups|AC-1"', 'class="tile violated" data-id="pop-ups|AC-2"', 'class="tile missing" data-id="pop-ups|AC-81"',
      '1 met · 1 violated · 1 missing · 0 unclear · score 75', "From Caliber's check at e1ff000", 'Out of scope (1): Adds a debug overlay', 'Hard block allows a campaign.', 'No exit path.');
    lacks(out, 'lib/secret', ' stale', 'branch moved on', 'differs', 'Derived');
    out = agent(c1, 'ffff0000');
    has(out, 'class="tile met stale"', 'Checked at e1ff000, branch moved on');
    has(agent(conformanceOf(conf({ verdicts: { met: 2, violated: 1, missing: 1, unclear: 0 } }))), 'AC list differs from the checked one');
    has(agent(conformanceOf(conf({ unmet: [{ id: 'AC-1', status: 'unclear', note: 'n' }], verdicts: { met: 2, violated: 0, missing: 0, unclear: 1 } }))), 'class="tile unclear" data-id="pop-ups|AC-1"');
    out = agent(conformanceOf(conf({ state: 'not_linked' }))); // fallback: derived
    has(out, 'Derived (no check verdicts)', 'class="tile none"');
    has(agent(conformanceOf(conf({ spec_key: 'catalogues' }))), 'Derived (no check verdicts)'); // another spec's verdicts are not this PRD's
    // project screen: the PRD's branch check (Work block) supplies the verdicts
    const bst = { branches: { 'feature/pop-ups': { pr: 40, state: 'open', repo: 'a/b', label: 'Passed', conformance: conformanceOf(conf({ head_sha: 'bbb' })) } } };
    out = render({ dir, branch: 'x', gathered: g, now: 1700500000, status: bst });
    has(out, 'class="tile violated" data-id="pop-ups|AC-2"', "From Caliber's check at bbb");
    lacks(out, ' stale');
    has(render({ dir, branch: 'x', gathered: g, status: { branches: { 'feature/pop-ups': { ...bst.branches['feature/pop-ups'], conformance: conformanceOf(conf({ head_sha: 'zzz' })) } } } }), 'class="tile met stale"');
    const viaServer = await serverStatus({ slug: 's', keys: [], branches: [{ name: 'feature/pop-ups', sha: 'bbb', base: 'main' }] }, async (body) => ({ status: 200, text: JSON.stringify({ jsonrpc: '2.0', id: body.id, result: text({ change: { repo: 'a/b', pr_number: 40, state: 'open', display: { label: 'L' } }, ...conf({ head_sha: 'bbb' }) }) }) }));
    eq(viaServer.branches['feature/pop-ups'].conformance.verdicts.violated, 1);

    // board: columns by spec status without server data, by delivery with it; counts, order, empty columns
    const colsOf = (o) => [...o.matchAll(/<div class="col( empty)?"><div class="ch"><span>([^<]*)<\/span><span>(\d+)<\/span>/g)].map((m) => `${m[2]}:${m[3]}`);
    out = render({ dir, branch: 'x' });
    has(out, 'Board by spec status');
    eq(colsOf(out), ['draft:1', 'in review:1', 'approved:1']);
    eq(out.indexOf('Q4 cleanup') < out.indexOf('Pop-ups &lt;b&gt;') && out.indexOf('Pop-ups &lt;b&gt;') < out.indexOf('Catalogues'), true); // left to right
    eq(out.split('Pop-ups — technical specification').length, 2); // the tech spec is inside its PRD card, not a card of its own
    const live = { specs: { 'pop-ups': { delivery: 'in_progress' }, catalogues: { delivery: 'implemented' } } };
    out = render({ dir, branch: 'x', status: live });
    has(out, 'Board by delivery status', '<div class="col empty"><div class="ch"><span>deployed</span><span>0</span></div></div>');
    eq(colsOf(out), ['not started:1', 'in progress:1', 'implemented:1', 'deployed:0', 'verified:0']); // the brief has no delivery: not started
    eq(colsOf(render({ dir, branch: 'x', status: { specs: { 'pop-ups': { status: 'weird' } } } })).includes('weird:1'), true); // an unknown status gets a column
    const wk = { a: [{ name: 'b1', rigs: [{ running: 1 }] }], b: [{ name: 'b2', rigs: [] }], c: [{ name: 'b3', rigs: [{ running: 0 }] }] };
    const bs = { branches: { b1: { state: 'merged', pr: 1 }, b2: { state: 'open', pr: 2 }, b3: { state: 'open', pr: null } } };
    eq([rank('a', wk, bs), rank('b', wk, bs), rank('c', wk, bs), rank('none', wk, bs)], [2, 1, 0, 0]); // running rig, then open PR
    eq(render({ dir, branch: 'x', screen: 'agent', rig: 'popups' }).includes('class="board"'), false); // agent screen unchanged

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
    console.log(render({ ...opts, status, note }) ?? page('<p class="note">Not a Caliber project</p>'));
  }
}
