// Artifacts tab: the documents an agent wrote and the pages Claude published, from its session transcript.
// Reads PR_TRANSCRIPT (Claude Code session JSONL), prints the `files` JSON, newest first. Node 22, no dependencies.
//   node artifacts.mjs              run as the tab (env PR_TRANSCRIPT)
//   node artifacts.mjs --self-test  check against a generated sample transcript
import { createReadStream, existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, extname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const DOC_EXT = new Set(['.md', '.markdown', '.mdx', '.txt', '.html', '.htm']);
const WRITERS = new Set(['Write', 'Edit', 'MultiEdit']);
// Same pattern as lib/chat/transcript.dart `artifactUrl`.
const ARTIFACT_URL = /https:\/\/claude\.ai\/(?:code\/)?artifact\/[A-Za-z0-9-]+/;

const resultText = (c) => (typeof c === 'string' ? c : Array.isArray(c) ? c.map((b) => b?.text ?? '').join('\n') : '');

/** Cards for one transcript, newest touch first. `exists` is injectable for the self-test. */
export async function artifactCards(transcript, exists = existsSync) {
  const calls = new Map(); // tool_use id -> { name, input }
  const touched = new Map(); // key -> { card, seq }; a later touch moves the card to the front
  let seq = 0;
  const touch = (key, card) => { touched.delete(key); touched.set(key, { card, seq: seq++ }); };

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
        if (!call) continue;
        if (WRITERS.has(call.name)) {
          const p = call.input.file_path;
          if (typeof p === 'string' && DOC_EXT.has(extname(p).toLowerCase())) touch(p, { path: p, title: basename(p) });
        } else if (call.name === 'Artifact') {
          const url = ARTIFACT_URL.exec(resultText(b.content))?.[0];
          if (url) touch(url, { url, title: basename(call.input.file_path ?? '') || 'Artifact' });
        }
      }
    }
  }
  return [...touched.values()].sort((a, b) => b.seq - a.seq).map((t) => t.card).filter((c) => c.url || exists(c.path));
}

async function selfTest() {
  const dir = mkdtempSync(join(tmpdir(), 'pr-artifacts-'));
  try {
    const use = (id, name, input) => ({ message: { content: [{ type: 'tool_use', id, name, input }] } });
    const res = (id, content, is_error = false) => ({ message: { content: [{ type: 'tool_result', tool_use_id: id, content, is_error }] } });
    const rows = [
      use('1', 'Write', { file_path: '/p/plan.md' }), res('1', 'ok'),
      use('2', 'Write', { file_path: '/p/main.dart' }), res('2', 'ok'), // not a document
      use('3', 'Artifact', { file_path: '/tmp/report.html' }), res('3', [{ type: 'text', text: 'Published https://claude.ai/code/artifact/ab-12' }]),
      use('4', 'Edit', { file_path: '/p/plan.md' }), res('4', 'ok'), // touched again: moves to the front
      use('5', 'Write', { file_path: '/p/gone.md' }), res('5', 'ok'), // no longer on disk
      use('6', 'Write', { file_path: '/p/failed.md' }), res('6', 'denied', true), // failed write
      { isSidechain: true, ...use('7', 'Write', { file_path: '/p/sub.md' }) }, { isSidechain: true, ...res('7', 'ok') },
    ];
    const file = join(dir, 't.jsonl');
    writeFileSync(file, rows.map((r) => JSON.stringify(r)).join('\n') + '\nnot json\n');
    const got = await artifactCards(file, (p) => p !== '/p/gone.md');
    const want = [{ path: '/p/plan.md', title: 'plan.md' }, { url: 'https://claude.ai/code/artifact/ab-12', title: 'report.html' }];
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
