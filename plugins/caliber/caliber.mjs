// Caliber tab: what a repo has locally of its Caliber project, read-only, as an HTML page styled like the app.
// No network, no tokens. Reads the `<!-- caliber:start -->` block in CLAUDE.md / AGENTS.md (or
// `git config --local caliber.project`), `.caliber/specs/*.md`, and, with ~/.config/pocketrig/caliber-token, the read-only token file (comments and progress).
// Node 22, no dependencies.
//   node caliber.mjs              run as the tab (env PR_SCREEN, PR_CWD, PR_PROJECT, PR_RIG)
//   node caliber.mjs --self-test  check against a generated fixture
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, statSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const PORTAL = 'https://app.caliberhq.io';
const BLOCK = /<!--\s*caliber:start[^>]*-->([\s\S]*?)<!--\s*caliber:end\s*-->/;
const STOP = new Set(['app', 'rig', 'feature', 'feat', 'fix', 'the', 'and', 'for', 'of', 'to', 'in', 'a', 'main', 'master', 'wip', 'new', 'v1', 'v2']);

const git = (dir, ...args) => {
  const r = spawnSync('git', ['-C', dir, ...args], { encoding: 'utf8' });
  return r.status === 0 ? r.stdout.trim() : '';
};

/** `key: value` lines between the first two `---` lines. Quotes are stripped, ` # comment` and `null` dropped. */
export function frontmatter(text) {
  const m = /^---\r?\n([\s\S]*?)\r?\n---/.exec(text);
  if (!m) return null;
  const out = {};
  for (const line of m[1].split(/\r?\n/)) {
    const kv = /^([A-Za-z_][\w-]*):\s*(.*)$/.exec(line);
    if (!kv) continue;
    let v = kv[2].trim();
    if (!/^["']/.test(v)) v = v.replace(/\s+#.*$/, '');
    v = v.replace(/^(["'])(.*)\1$/, '$2');
    out[kv[1]] = v === 'null' || v === '~' ? '' : v;
  }
  return out;
}

/** AC-n lines at the start of a line (list item, heading or bold), first one per number wins. */
export function criteria(body) {
  const seen = new Map();
  for (const line of body.split(/\r?\n/)) {
    const m = /^[\s>#*-]*\**(AC-\d+)\**[\s:.)–—-]*(.*)$/.exec(line);
    if (m && !seen.has(m[1])) seen.set(m[1], m[2].replace(/\*+/g, '').trim());
  }
  return [...seen];
}

/** Lowercased word tokens without stop words; a dashed key also yields its joined form ("pop-ups" → pop, ups, popups). */
export function tokens(text) {
  const words = String(text ?? '').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean);
  const out = new Set(words);
  for (const w of String(text ?? '').toLowerCase().split(/[^a-z0-9-]+/)) if (w.includes('-')) out.add(w.replace(/-/g, ''));
  return new Set([...out].filter((t) => t.length > 1 && !STOP.has(t)));
}

/**
 * The one PRD a rig is about: score = distinct rig-name and branch tokens found in the PRD's key and title, or in the
 * key and title of a tech spec whose parent it is (the best of those). Clear = top score above zero and above the next.
 * Returns {prd, hits} or {prd: null, tie: [prds]} (tie empty when nothing scored).
 */
export function matchPrd(prds, techs, { rig, branch }) {
  const want = new Set([...tokens(rig), ...tokens(branch)]);
  const hitsOf = (...texts) => [...want].filter((t) => texts.some((x) => tokens(x).has(t)));
  const scored = prds.map((prd) => {
    const own = hitsOf(prd.fm.key, prd.fm.title);
    const viaTech = techs.filter((t) => t.fm.parent === prd.fm.key).map((t) => hitsOf(t.fm.key, t.fm.title));
    const hits = [own, ...viaTech].reduce((a, b) => (b.length > a.length ? b : a), []);
    return { prd, hits };
  }).filter((s) => s.hits.length).sort((a, b) => b.hits.length - a.hits.length);
  if (scored.length === 1 || (scored.length > 1 && scored[0].hits.length > scored[1].hits.length)) return scored[0];
  return { prd: null, tie: scored.filter((s) => s.hits.length === scored[0]?.hits.length).map((s) => s.prd) };
}

/** The slug: git config, else the block's text (a portal /projects/<slug> link, `project: <slug>`), else a spec's portal link. */
function projectSlug(top, block, specs) {
  const fromConfig = git(top, 'config', '--local', 'caliber.project');
  if (fromConfig) return fromConfig;
  const inBlock = /\/projects\/([\w.-]+)/.exec(block ?? '')?.[1] ?? /\bproject(?:\s+slug)?\s*[:=]\s*`?([\w.-]+)`?/i.exec(block ?? '')?.[1];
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
header{margin-bottom:16px}h1{margin:0;font-size:15px;font-weight:600}
.links{display:flex;gap:12px;margin-top:6px;font-size:12px}
h2{margin:20px 0 8px;font:600 11px/1 var(--mono);letter-spacing:.06em;text-transform:uppercase;color:var(--muted)}
.card{border:1px solid var(--border);background:var(--ground);padding:12px;margin-bottom:12px}
.title{font-weight:600;font-size:14px}
.meta{margin-top:4px;font-size:11px;color:var(--muted);display:flex;flex-wrap:wrap;gap:4px 12px}
.chip{display:inline-block;padding:1px 6px;border:1px solid currentColor;font-size:10px;letter-spacing:.04em;text-transform:uppercase;color:var(--muted)}
.chip.in_review,.chip.in_progress{color:var(--amber)}.chip.approved,.chip.done,.chip.delivered{color:var(--added)}
.bar{height:6px;background:var(--fill);border:1px solid var(--border);margin-top:10px}.bar>i{display:block;height:100%;background:var(--added)}
.cap{margin-top:4px;font-size:11px;color:var(--muted)}
.tech{margin-top:10px;border-top:1px solid var(--divider)}
.tech .row{padding:8px 0 0 12px;font-size:12px}.tech .row .k{font-size:11px;color:var(--muted);margin-left:8px}
details{margin-top:10px;border-top:1px solid var(--divider);padding-top:8px}
summary{cursor:pointer;font:600 11px var(--mono);color:var(--muted);letter-spacing:.04em;text-transform:uppercase}
ol{list-style:none;margin:8px 0 0;padding:0}li.ac{padding:3px 0;display:flex;gap:8px}
li.ac b{flex:none;font:600 11px/1.6 var(--mono);color:var(--muted)}li.ac.on b{color:var(--added)}
.line{padding:6px 0;border-bottom:1px solid var(--divider)}
.note{color:var(--muted);margin:0 0 12px}.foot{margin-top:16px;font-size:11px;color:var(--faint)}
`;

const page = (body) => `<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Caliber</title><style>${CSS}</style></head>
<body>${body}</body></html>
`;

const chip = (status) => (status ? `<span class="chip ${esc(status.replace(/\W/g, '_'))}">${esc(status.replace(/_/g, ' '))}</span>` : '');
const open = (s) => link(s.fm.resource, 'Open');

/** One PRD: header, meta (key, version, comments, delivery), progress when known, tech specs, ACs. */
function card(prd, techs, status, { expanded = false } = {}) {
  const { fm, body } = prd;
  const st = status?.specs?.[fm.key] ?? {};
  const acs = criteria(body);
  const covered = Array.isArray(st.ac_covered) ? st.ac_covered.map(Number) : null;
  const done = covered ? acs.filter(([n]) => covered.includes(Number(n.slice(3)))).length : 0;
  const meta = [fm.key && `<span class="key">${esc(fm.key)}</span>`, fm.version && `<span>v${esc(fm.version)}</span>`,
    Number.isFinite(st.open_comments) && `<span>${st.open_comments} open comment${st.open_comments === 1 ? '' : 's'}</span>`,
    st.delivery && `<span>${esc(String(st.delivery).replace(/_/g, ' '))}</span>`].filter(Boolean).join('');
  const own = (t) => status?.specs?.[t.fm.key]?.open_comments;
  const techRows = techs.map((t) => `<div class="row"><span>${esc(t.fm.title || t.fm.key)}<span class="k">${esc(t.fm.key)}${Number.isFinite(own(t)) ? ` · ${own(t)} open` : ''}</span></span><span>${chip(t.fm.status)} ${open(t)}</span></div>`).join('');
  return `<section class="card">
<div class="row"><span class="title">${esc(fm.title || fm.key)}</span><span>${chip(fm.status)} ${open(prd)}</span></div>
<div class="meta">${meta}</div>
${covered && acs.length ? `<div class="bar"><i style="width:${Math.round((100 * done) / acs.length)}%"></i></div><div class="cap">${done} of ${acs.length} acceptance criteria covered</div>` : ''}
${techs.length ? `<div class="tech">${techRows}</div>` : ''}
${acs.length ? `<details${expanded ? ' open' : ''}><summary>Acceptance criteria (${acs.length})</summary><ol>${acs.map(([n, t]) => `<li class="ac${covered?.includes(Number(n.slice(3))) ? ' on' : ''}"><b>${esc(n)}</b><span>${esc(t)}</span></li>`).join('')}</ol></details>` : ''}
</section>`;
}

const TOKEN_FILE = join(homedir(), '.config', 'pocketrig', 'caliber-token');
const MCP = 'https://app.caliberhq.io/mcp';
// The only tools this file ever sends; every one is a read.
const READ_TOOLS = new Set(['list_comments', 'read_spec']);

/** The token, or {note}: 'missing' (no file) or 'perms' (group/world readable: not used). */
export function readToken(file = TOKEN_FILE) {
  let st;
  try { st = statSync(file); } catch { return { note: 'missing' }; }
  if (st.mode & 0o077) return { note: 'perms' };
  try { return { token: readFileSync(file, 'utf8').trim() }; } catch { return { note: 'missing' }; }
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
  const datas = text.split(/\r?\n/).filter((l) => l.startsWith('data:')).map((l) => l.slice(5).trim());
  for (const d of datas.reverse()) { try { return JSON.parse(d); } catch { /* next */ } }
  return null;
}

/** Open comments in a list_comments result: an array, or {comments: [...]}; resolved ones do not count. */
export function openComments(data) {
  const list = Array.isArray(data) ? data : data?.comments;
  if (!Array.isArray(list)) return null;
  return list.filter((c) => !c.resolved && !c.resolved_at && !/^(resolved|closed|dismissed)$/i.test(c.status ?? '')).length;
}

/** What one spec shows: open comments from list_comments, delivery (and AC coverage when given) from read_spec. */
export function specStatus(comments, spec) {
  const out = {};
  const n = openComments(comments);
  if (n != null) out.open_comments = n;
  const d = spec?.delivery_status ?? spec?.delivery;
  if (typeof d === 'string' && d) out.delivery = d;
  const cov = spec?.ac_covered;
  if (Array.isArray(cov)) out.ac_covered = cov;
  return out;
}

/**
 * Ask the Caliber server (read tools only) about each spec key. `post(body, headers)` returns {status, text, headers};
 * the real one is fetch with a 10 s budget. Any failure returns null: no error text ever leaves, so no token can.
 */
export async function serverStatus(keys, post) {
  try {
    let rpcId = 0;
    const call = async (method, params, note = false) => {
      const r = await post({ jsonrpc: '2.0', ...(note ? {} : { id: ++rpcId }), method, params });
      if (r.status >= 400) throw new Error('http');
      return note ? null : rpcBody(r.text);
    };
    await call('initialize', { protocolVersion: '2025-03-26', capabilities: {}, clientInfo: { name: 'pocketrig-caliber', version: '3' } });
    await call('notifications/initialized', {}, true);
    const tools = new Map((await call('tools/list', {}))?.result?.tools?.map((t) => [t.name, t]) ?? []);
    const argName = (tool) => ['key', 'spec_key', 'spec'].find((a) => tools.get(tool)?.inputSchema?.properties?.[a]);
    const get = async (tool, key) => {
      const arg = argName(tool);
      if (!READ_TOOLS.has(tool) || !arg) return null;
      return toolData(await call('tools/call', { name: tool, arguments: { [arg]: key } }));
    };
    const specs = {};
    for (const key of keys) {
      const st = specStatus(await get('list_comments', key), await get('read_spec', key));
      if (Object.keys(st).length) specs[key] = st;
    }
    return { specs, fetched_at: new Date().toISOString().slice(0, 16) + 'Z' };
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

/** The tab's HTML, or null when the directory is not linked to Caliber. `screen` is PR_SCREEN; `rig` the rig's name. */
export function render({ dir, branch, screen = 'project', rig = '', status = null, note = '' }) {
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

  const slug = projectSlug(top, block, specs);
  const prds = specs.filter((s) => s.fm.kind === 'prd');
  const techs = specs.filter((s) => s.fm.kind === 'tech_spec');
  const techsOf = (p) => techs.filter((t) => t.fm.parent === p.fm.key);
  const others = specs.filter((s) => s.fm.kind !== 'prd' && !(s.fm.kind === 'tech_spec' && prds.some((p) => p.fm.key === s.fm.parent)));

  const links = slug ? [link(`${PORTAL}/projects/${slug}`, 'Project'), branch && link(`${PORTAL}/projects/${slug}/assure/branch/${encodeURI(branch)}`, `Branch ${branch}`)].filter(Boolean) : [];
  let out = `<header><h1>Caliber${slug ? ` · <span class="mono">${esc(slug)}</span>` : ''}</h1>${links.length ? `<div class="links">${links.join('')}</div>` : ''}</header>`;
  if (!slug) out += '<p class="note">Linked to Caliber, but no project slug found in the block or <span class="mono">git config caliber.project</span>.</p>';
  if (!specs.length) out += '<p class="note">No specs in <span class="mono">.caliber/specs/</span> yet. Run <span class="mono">/caliber:setup</span> or <span class="mono">update_specs</span> on the host.</p>';

  const compact = (list) => list.map((s) => `<div class="line row"><span>${esc(s.fm.title || s.fm.key)}<span class="k" style="margin-left:8px;color:var(--muted)">${esc(s.fm.key)}</span></span><span>${chip(s.fm.status)} ${open(s)}</span></div>`).join('');
  if (screen === 'rig') {
    const m = matchPrd(prds, techs, { rig, branch });
    if (m.prd) {
      out += `<p class="note">Matched on <span class="mono">${esc(m.hits.join(', '))}</span></p>${card(m.prd, techsOf(m.prd), status, { expanded: true })}`;
    } else {
      out += `<p class="note">No PRD matches rig <span class="mono">${esc(rig || 'this rig')}</span>${m.tie.length > 1 ? ' clearly' : ''}.</p>`;
      if (prds.length) out += `<h2>PRDs</h2>${compact(prds)}`;
    }
  } else {
    out += prds.map((p) => card(p, techsOf(p), status)).join('');
    const kinds = [['brief', 'Briefs'], ['plan', 'Plans'], ['tech_spec', 'Tech specs'], ...[...new Set(others.map((s) => s.fm.kind))].filter((k) => !['brief', 'plan', 'tech_spec'].includes(k)).map((k) => [k, k || 'Other'])];
    for (const [kind, label] of kinds) {
      const of = others.filter((s) => s.fm.kind === kind);
      if (of.length) out += `<h2>${esc(label)}</h2>${compact(of)}`;
    }
  }
  const notes = { missing: `Add a Caliber token to show comments and progress (<span class="mono">~/.config/pocketrig/caliber-token</span>, read-only, mode 600)`,
    perms: 'Caliber token file is readable by others, so it is not used. Run <span class="mono">chmod 600 ~/.config/pocketrig/caliber-token</span>',
    unreachable: 'Caliber unreachable' };
  if (notes[note]) out += `<p class="foot">${notes[note]}</p>`;
  else if (status?.fetched_at) out += `<p class="foot">Status fetched ${esc(status.fetched_at)}</p>`;
  return page(out);
}

/** Spec keys worth asking the server about: PRDs and tech specs (the ones the page shows status for). */
function keysOf(top) {
  const d = join(top, '.caliber', 'specs');
  return existsSync(d) ? readdirSync(d).filter((f) => f.endsWith('.md') && f !== 'index.md').flatMap((f) => {
    const fm = frontmatter(readFileSync(join(d, f), 'utf8'));
    return fm?.key && ['prd', 'tech_spec'].includes(fm.kind) ? [fm.key] : [];
  }) : [];
}

async function selfTest() {
  const eq = (got, want) => { if (JSON.stringify(got) !== JSON.stringify(want)) throw new Error(`got ${JSON.stringify(got)} want ${JSON.stringify(want)}`); };
  const has = (out, ...wants) => { for (const w of wants) if (!out.includes(w)) throw new Error(`missing ${JSON.stringify(w)} in\n${out}`); };
  const lacks = (out, ...nots) => { for (const w of nots) if (out.includes(w)) throw new Error(`unexpected ${JSON.stringify(w)}`); };

  // matching: rig name hit, branch hit, tech spec counts for its parent, tie, none
  const p = (key, title) => ({ fm: { key, title, kind: 'prd' } });
  const prds = [p('pop-ups', 'Pop-ups'), p('billing-export', 'Billing export'), p('onboarding', 'Onboarding flow')];
  const techs = [{ fm: { key: 'sync-engine', title: 'Sync engine', kind: 'tech_spec', parent: 'onboarding' } }];
  eq(matchPrd(prds, techs, { rig: 'popups-app', branch: 'main' }).prd?.fm.key, 'pop-ups');
  eq(matchPrd(prds, techs, { rig: 'team', branch: 'feature/billing-export' }).prd?.fm.key, 'billing-export');
  eq(matchPrd(prds, techs, { rig: 'sync-rig', branch: '' }).prd?.fm.key, 'onboarding');
  eq(matchPrd(prds, techs, { rig: 'billing-popups', branch: '' }).prd, null); // tie
  eq(matchPrd(prds, techs, { rig: 'billing-popups', branch: '' }).tie.length, 2);
  eq(matchPrd(prds, techs, { rig: 'mobile-app', branch: 'main' }).tie, []); // none
  eq([...tokens('The Pop-ups feature app')].sort(), ['pop', 'popups', 'ups']);

  const dir = mkdtempSync(join(tmpdir(), 'pr-caliber-'));
  try {
    eq(render({ dir, branch: 'x' }), null); // nothing linked
    mkdirSync(join(dir, '.caliber', 'specs'), { recursive: true });
    writeFileSync(join(dir, 'CLAUDE.md'), '# x\n<!-- caliber:start v=4 -->\nProject: https://app.caliberhq.io/projects/demo-app/\n<!-- caliber:end -->\n');
    const spec = (name, text) => writeFileSync(join(dir, '.caliber', 'specs', name), text);
    spec('index.md', '# index\n');
    spec('pop-ups.md', `---
key: pop-ups
kind: prd
title: "Pop-ups <b>x</b>"
status: in_review        # draft → in_review → approved
version: 3
parent: null
resource: "https://app.caliberhq.io/projects/demo-app/define/pop-ups"
---
Cites login AC-3 in prose, not a criterion line.
- **AC-1** A pop-up shows once per day.
- AC-2: It can be <dismissed> & more.
`);
    spec('pop-ups-tech.md', '---\nkey: pop-ups-tech\nkind: tech_spec\ntitle: Pop-up service\nstatus: draft\nversion: 1\nparent: pop-ups\nresource: https://app.caliberhq.io/projects/demo-app/build/pop-ups-tech\n---\nbody AC-9\n');
    spec('billing.md', '---\nkey: billing\nkind: prd\ntitle: Billing\nstatus: approved\nversion: 1\nresource: javascript:alert(1)\n---\n- AC-1 Invoices\n');
    spec('brief.md', '---\nkey: q4-brief\nkind: brief\ntitle: Q4 brief\nstatus: draft\n---\n');

    let out = render({ dir, branch: 'feature/pop-ups' });
    has(out, 'demo-app', '/projects/demo-app/assure/branch/feature/pop-ups', 'Pop-ups &lt;b&gt;x&lt;/b&gt;', 'class="chip in_review"',
      'Pop-up service', '<h2>Briefs</h2>', 'Q4 brief', 'It can be &lt;dismissed&gt; &amp; more.', '<details><summary>');
    lacks(out, '<b>x</b>', 'AC-3', 'AC-9', 'javascript:', 'comment', 'class="bar"', 'Status fetched'); // nothing without the status file
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'popups' });
    has(out, 'Matched on', '<details open>', 'Pop-up service');
    lacks(out, 'Billing');
    out = render({ dir, branch: 'x', screen: 'rig', rig: 'team' });
    has(out, 'No PRD matches rig <span class="mono">team</span>', '<h2>PRDs</h2>', 'Billing');

    // server part: recorded fake responses, no network
    const tool = (name, prop) => ({ name, inputSchema: { properties: { [prop]: {} } } });
    const sent = [];
    const fake = async (body) => {
      sent.push(body.method === 'tools/call' ? body.params.name : body.method);
      const reply = (result) => ({ status: 200, text: `event: message\ndata: ${JSON.stringify({ jsonrpc: '2.0', id: body.id, result })}\n\n` });
      if (body.method === 'tools/list') return reply({ tools: [tool('list_comments', 'spec_key'), tool('read_spec', 'key'), tool('save_spec', 'key')] });
      if (body.method === 'tools/call') {
        const key = Object.values(body.params.arguments)[0];
        if (body.params.name === 'list_comments') return reply({ content: [{ type: 'text', text: JSON.stringify({ comments: key === 'pop-ups' ? [{}, {}, { resolved: true }, { status: 'open' }] : [{ status: 'resolved' }] }) }] });
        return reply({ structuredContent: key === 'pop-ups' ? { delivery_status: 'in_progress', ac_covered: [1] } : {} });
      }
      return reply({});
    };
    const got = await serverStatus(['pop-ups', 'pop-ups-tech'], fake);
    eq(got.specs, { 'pop-ups': { open_comments: 3, delivery: 'in_progress', ac_covered: [1] }, 'pop-ups-tech': { open_comments: 0 } });
    if (sent.some((m) => !['initialize', 'notifications/initialized', 'tools/list', 'list_comments', 'read_spec'].includes(m))) throw new Error(`sent ${sent}`);
    eq(await serverStatus(['x'], async () => { throw new Error('Bearer secret-token'); }), null);
    eq(await serverStatus(['x'], async () => ({ status: 401, text: '' })), null);
    // token file: missing, loose mode, ok
    eq(readToken(join(dir, 'none')), { note: 'missing' });
    writeFileSync(join(dir, 'tok'), ' abc\n', { mode: 0o644 });
    eq(readToken(join(dir, 'tok')), { note: 'perms' });
    chmodSync(join(dir, 'tok'), 0o600);
    eq(readToken(join(dir, 'tok')), { token: 'abc' });

    has(render({ dir, branch: 'x', note: 'missing' }), 'Add a Caliber token', 'caliber-token');
    has(render({ dir, branch: 'x', note: 'perms' }), 'readable by others');
    has(render({ dir, branch: 'x', note: 'unreachable' }), 'Caliber unreachable');
    out = render({ dir, branch: 'x', status: got });
    has(out, '3 open comments', '1 of 2 acceptance criteria covered', 'width:50%', 'in progress', '0 open', 'Status fetched', 'class="ac on"');
    console.log('caliber self-test ok');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === '--self-test') await selfTest();
  else {
    const e = process.env;
    const dir = (e.PR_SCREEN === 'agent' ? e.PR_CWD : e.PR_PROJECT) || e.PR_CWD || e.PR_PROJECT || process.cwd();
    const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
    const t = readToken();
    const keys = t.token ? keysOf(top) : [];
    const status = keys.length ? await serverStatus(keys, httpPost(t.token)) : null;
    const note = t.token ? (keys.length && !status ? 'unreachable' : '') : t.note;
    console.log(render({ dir, branch: git(top, 'branch', '--show-current'), screen: e.PR_SCREEN, rig: e.PR_RIG, status, note }) ?? page('<p class="note">Not a Caliber project</p>'));
  }
}
