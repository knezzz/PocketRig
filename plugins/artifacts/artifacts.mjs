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

const resultText = (c) => (typeof c === 'string' ? c : Array.isArray(c) ? c.map((b) => b?.text ?? '').join('\n') : '');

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
        if (call?.name !== 'Artifact') continue;
        const url = ARTIFACT_URL.exec(resultText(b.content))?.[0];
        if (!url) continue;
        cards.delete(url);
        cards.set(url, { url, title: basename(call.input.file_path ?? '') || 'Artifact' });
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
      use('7', 'Artifact', { action: 'list' }), res('7', 'no link here'), // no URL: skipped
      { isSidechain: true, ...use('8', 'Artifact', { file_path: '/tmp/sub.html' }) }, { isSidechain: true, ...res('8', 'https://claude.ai/artifact/ff-78') },
    ].flat();
    const file = join(dir, 't.jsonl');
    writeFileSync(file, rows.map((r) => JSON.stringify(r)).join('\n') + '\nnot json\n');
    const got = await artifactCards(file);
    const want = [{ url: 'https://claude.ai/code/artifact/ab-12', title: 'report.html' }, { url: 'https://claude.ai/artifact/cd-34', title: 'second.html' }];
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
