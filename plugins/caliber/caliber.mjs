// Caliber tab: what a repo has locally of its Caliber project, read-only. No network, no tokens.
// Reads the `<!-- caliber:start -->` block in CLAUDE.md / AGENTS.md (or `git config --local caliber.project`) and
// `.caliber/specs/*.md`, and prints Markdown. Node 22, no dependencies.
//   node caliber.mjs              run as the tab (env PR_SCREEN, PR_CWD, PR_PROJECT)
//   node caliber.mjs --self-test  check against a generated fixture
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const PORTAL = 'https://app.caliberhq.io';
const KINDS = [['prd', 'PRDs'], ['brief', 'Briefs'], ['tech_spec', 'Tech specs'], ['plan', 'Plans']];
const BLOCK = /<!--\s*caliber:start[^>]*-->([\s\S]*?)<!--\s*caliber:end\s*-->/;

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

export function render({ dir, branch }) {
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
  const configured = git(top, 'config', '--local', 'caliber.project');
  if (!block && !configured && !specs.length) return null;

  const slug = projectSlug(top, block, specs);
  const lines = [`# Caliber${slug ? ` · ${slug}` : ''}`, ''];
  if (slug) {
    const links = [`[Project](${PORTAL}/projects/${slug})`];
    if (branch) links.push(`[Branch \`${branch}\`](${PORTAL}/projects/${slug}/assure/branch/${encodeURI(branch)})`);
    lines.push(links.join(' · '), '');
  } else lines.push('_Linked to Caliber, but no project slug found in the block or `git config caliber.project`._', '');
  if (!specs.length) lines.push('_No specs in `.caliber/specs/` yet. Run `/caliber:setup` or `update_specs` on the host._');

  const known = new Set(KINDS.map(([k]) => k));
  const groups = [...KINDS, ...[...new Set(specs.map((s) => s.fm.kind).filter((k) => k && !known.has(k)))].map((k) => [k, k])];
  for (const [kind, label] of groups) {
    const of = specs.filter((s) => s.fm.kind === kind);
    if (!of.length) continue;
    lines.push(`## ${label}`, '');
    for (const { fm, body } of of) {
      const meta = [fm.key && `\`${fm.key}\``, fm.status, fm.version && `v${fm.version}`, fm.parent && `parent \`${fm.parent}\``].filter(Boolean);
      lines.push(`- **${fm.title || fm.key}**${meta.length ? ' · ' + meta.join(' · ') : ''}${fm.resource ? ` · [portal](${fm.resource})` : ''}`);
      if (kind === 'prd') for (const [n, text] of criteria(body)) lines.push(`  - ${n}${text ? ' ' + text : ''}`);
    }
    lines.push('');
  }
  return lines.join('\n').trimEnd() + '\n';
}

function selfTest() {
  const dir = mkdtempSync(join(tmpdir(), 'pr-caliber-'));
  try {
    const eq = (got, want) => { if (got !== want) throw new Error(`got ${JSON.stringify(got)} want ${JSON.stringify(want)}`); };
    eq(render({ dir, branch: 'x' }), null); // nothing linked
    mkdirSync(join(dir, '.caliber', 'specs'), { recursive: true });
    writeFileSync(join(dir, 'CLAUDE.md'), '# x\n<!-- caliber:start v=4 -->\nProject: https://app.caliberhq.io/projects/demo-app/\n<!-- caliber:end -->\n');
    writeFileSync(join(dir, '.caliber', 'specs', 'index.md'), '# index\n');
    writeFileSync(join(dir, '.caliber', 'specs', 'pop-ups.md'), `---
caliber: 1
key: pop-ups
kind: prd
title: "Pop-ups"
status: in_review        # draft → in_review → approved
version: 3
parent: null
resource: "https://app.caliberhq.io/projects/demo-app/define/pop-ups"
---
# Pop-ups
Cites login AC-3 in prose, not a criterion line.
- **AC-1** A pop-up shows once per day.
- AC-2: It can be dismissed.
`);
    writeFileSync(join(dir, '.caliber', 'specs', 'pop-ups-tech.md'), '---\nkey: pop-ups-tech\nkind: tech_spec\ntitle: Pop-up service\nstatus: draft\nversion: 1\nparent: pop-ups\n---\nbody AC-9\n');
    const out = render({ dir, branch: 'feature/pop-ups' });
    for (const want of ['# Caliber · demo-app', '/projects/demo-app/assure/branch/feature/pop-ups', '## PRDs', '**Pop-ups** · `pop-ups` · in_review · v3',
      '  - AC-1 A pop-up shows once per day.', '  - AC-2 It can be dismissed.', '## Tech specs', 'parent `pop-ups`']) {
      if (!out.includes(want)) throw new Error(`missing ${JSON.stringify(want)} in\n${out}`);
    }
    if (out.includes('AC-3') || out.includes('AC-9')) throw new Error('prose or non-PRD AC leaked');
    console.log('caliber self-test ok');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === '--self-test') selfTest();
  else {
    const e = process.env;
    const dir = (e.PR_SCREEN === 'agent' ? e.PR_CWD : e.PR_PROJECT) || e.PR_CWD || e.PR_PROJECT || process.cwd();
    const top = git(dir, 'rev-parse', '--show-toplevel') || dir;
    console.log(render({ dir, branch: git(top, 'branch', '--show-current') }) ?? 'Not a Caliber project');
  }
}
