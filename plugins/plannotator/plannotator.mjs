// Plannotator tab: prints the review URL when a plan review is open on this host, else exits 1 with a reason on stderr.
// Plannotator in remote mode (PLANNOTATOR_REMOTE=1) serves its review UI on a fixed port (default 19432) on every
// interface, only while a review is open. Node 22, no dependencies.
//   node plannotator.mjs              run as the tab
//   node plannotator.mjs --self-test  check against a throwaway local server
import { execFileSync } from 'node:child_process';
import { createServer, connect } from 'node:net';
import { fileURLToPath } from 'node:url';

export const portIsOpen = (port, host = '127.0.0.1', ms = 1500) =>
  new Promise((resolve) => {
    const s = connect({ port, host });
    const done = (ok) => { s.destroy(); resolve(ok); };
    s.setTimeout(ms, () => done(false));
    s.once('connect', () => done(true));
    s.once('error', () => done(false));
  });

/** The host's Tailscale IPv4, or the `{address}` placeholder the app fills in when tailscale isn't on PATH. */
function address() {
  try {
    return execFileSync('tailscale', ['ip', '-4'], { encoding: 'utf8', timeout: 3000 }).split('\n')[0].trim() || '{address}';
  } catch {
    return '{address}';
  }
}

async function selfTest() {
  const srv = createServer().listen(0, '127.0.0.1');
  await new Promise((r) => srv.once('listening', r));
  const { port } = srv.address();
  const open = await portIsOpen(port);
  srv.close();
  await new Promise((r) => srv.once('close', r));
  const closed = await portIsOpen(port);
  if (!open || closed) throw new Error(`open=${open} closed=${closed}`);
  console.log('plannotator self-test ok');
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === '--self-test') await selfTest();
  else {
    const port = Number(process.env.PLANNOTATOR_PORT) || 19432;
    if (await portIsOpen(port)) console.log(`http://${address()}:${port}/`);
    else {
      console.error(`No plan review is open. Plannotator serves on port ${port} while an agent waits for plan approval.`);
      process.exit(1);
    }
  }
}
