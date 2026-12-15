// Artifacts tab: the claude.ai artifact links Claude published in this session, from its transcript.
// Reads PR_TRANSCRIPT (Claude Code session JSONL), prints the `files` JSON, newest first. Node 22, no dependencies.
//   node artifacts.mjs              run as the tab (env PR_TRANSCRIPT)
//   node artifacts.mjs --self-test  check against a generated sample transcript
import { createReadStream, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

// Same pattern as lib/chat/transcript.dart `artifactUrl`.
const ARTIFACT_URL = /https:\/\/claude\.ai\/(?:code\/)?artifact\/[A-Za-z0-9-]+/;

/** The calls that publish: the Artifact tool (its other actions list, read or quote templates) and the claude-artifacts server's. Same rule as
 *  lib/chat/media_index.dart `publishesArtifact`. */
const publishes = (name, input) =>
  name === 'Artifact'
    ? (input.action ?? 'publish') === 'publish'
    : /^mcp__claude-artifacts__(publish_files|publish_version|edit_version|create_from_type)$/.test(name);

const resultText = (c) => (typeof c === 'string' ? c : Array.isArray(c) ? c.map((b) => b?.text ?? '').join('\n') : '');

/** The `"title"` of a server's JSON answer, or undefined. */
const jsonTitle = (text) => {
  const m = /"title":\s*("(?:[^"\\]|\\.)*")/.exec(text);
  try { return m ? JSON.parse(m[1]) : undefined; } catch { return undefined; }
};

/** One card per published artifact URL, newest first; a republish moves its card to the front. */
export async function artifactCards(transcript) {
  const calls = new Map(); // tool_use id -> { name, input }
  const cards = new Map(); // url -> card; deleting and re-adding moves it last
  const lines = createInterface({ input: createReadStream(transcript), crlfDelay: Infinity });
  for await (const line of lines) {
    let j;
    try { j = JSON.parse(line); } catch { continue; } // a broken line is skipped, not fatal
    if (!j || typeof j !== 'object' || j.isSidechain === true) continue;
    const content = j.message?.content;
    if (!Array.isArray(content)) continue;
    for (const b of content) {
      if (b?.type === 'tool_use') calls.set(b.id, { name: b.name, input: b.input ?? {} });
      else if (b?.type === 'tool_result' && b.is_error !== true) {
        const call = calls.get(b.tool_use_id);
        if (!call || !publishes(call.name, call.input)) continue;
        const text = resultText(b.content);
        const url = ARTIFACT_URL.exec(text)?.[0];
        if (!url) continue;
        // A republish often names no title: keep the one the page had, and the file's name only when there never was one.
        const title = call.input.title || jsonTitle(text) || cards.get(url)?.title || basename(call.input.file_path ?? '') || 'Artifact';
        cards.delete(url);
        cards.set(url, { url, title });
      }
    }
  }
  return [...cards.values()].reverse();
}

async function selfTest() {
  const dir = mkdtempSync(join(tmpdir(), 'pr-artifacts-'));
  try {
    const use = (id, name, input) => ({ message: { content: [{ type: 'tool_use', id, name, input }] } });
    const res = (id, content, is_error = false) => ({ message: { content: [{ type: 'tool_result', tool_use_id: id, content, is_error }] } });
    const pub = (id, path, url, err) => [use(id, 'Artifact', { file_path: path }), res(id, [{ type: 'text', text: err ? 'denied' : `Published ${url}` }], !!err)];
    const rows = [
      use('1', 'Write', { file_path: '/p/plan.md' }), res('1', 'ok'), // written documents are not listed
      use('2', 'Edit', { file_path: '/p/page.html' }), res('2', 'ok'),
      ...pub('3', '/tmp/report.html', 'https://claude.ai/code/artifact/ab-12'),
      ...pub('4', '/tmp/second.html', 'https://claude.ai/artifact/cd-34'),
      ...pub('5', '/tmp/report.html', 'https://claude.ai/code/artifact/ab-12'), // republished: moves to the front, once
      ...pub('6', '/tmp/failed.html', 'https://claude.ai/code/artifact/ee-56', true), // failed publish: skipped
      use('7', 'Artifact', { action: 'list' }), res('7', 'https://claude.ai/artifact/aa-11'), // a list, a read or a template's link: not published here
      use('9', 'Artifact', { action: 'quickstart' }), res('9', 'start from https://claude.ai/artifact/bb-22'),
      use('10', 'mcp__claude-artifacts__read_artifact', { slug: 'x' }), res('10', '{"url":"https://claude.ai/artifact/cc-33"}'),
      use('11', 'mcp__claude-artifacts__publish_files', { title: 'Trip plan' }), res('11', '{"title":"Trip plan","url":"https://claude.ai/artifact/dd-44"}'),
      use('12', 'mcp__claude-artifacts__edit_version', { slug: 'y' }), res('12', '{"title":"A \\"quoted\\" page","url":"https://claude.ai/artifact/ee-55"}'),
      use('13', 'mcp__claude-artifacts__publish_files', { slug: 'x' }), res('13', '{"url":"https://claude.ai/artifact/dd-44"}'), // republished with no title: keeps its own
      { isSidechain: true, ...use('8', 'Artifact', { file_path: '/tmp/sub.html' }) }, { isSidechain: true, ...res('8', 'https://claude.ai/artifact/ff-78') },
    ].flat();
    const file = join(dir, 't.jsonl');
    writeFileSync(file, rows.map((r) => JSON.stringify(r)).join('\n') + '\nnot json\n');
    const got = await artifactCards(file);
    const want = [{ url: 'https://claude.ai/artifact/dd-44', title: 'Trip plan' }, { url: 'https://claude.ai/artifact/ee-55', title: 'A "quoted" page' },
      { url: 'https://claude.ai/code/artifact/ab-12', title: 'report.html' }, { url: 'https://claude.ai/artifact/cd-34', title: 'second.html' }];
    if (JSON.stringify(got) !== JSON.stringify(want)) throw new Error(`got ${JSON.stringify(got)}`);
    console.log('artifacts self-test ok');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === '--self-test') await selfTest();
  else if (process.env.PR_TRANSCRIPT) {
    try {
      const cards = await artifactCards(process.env.PR_TRANSCRIPT);
      if (cards.length) console.log(JSON.stringify(cards));
    } catch (e) {
      if (e.code !== 'ENOENT') throw e; // a transcript not written yet is an empty tab
    }
  }
}
