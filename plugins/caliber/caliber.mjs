// Caliber tab (PLACEHOLDER): shows `caliber status` for the project. The real command names are unconfirmed, see README.md.
// Edit COMMANDS once they are known; each entry becomes a section of the tab. Node 22, no dependencies.
import { spawnSync } from 'node:child_process';

// shortcut: one guessed command, replace with the confirmed progress / AC / PRD / review commands (see README.md)
const COMMANDS = [{ title: 'Status', args: ['status'] }];

const cwd = process.env.PR_PROJECT || process.cwd();
const probe = spawnSync('caliber', ['--version'], { encoding: 'utf8' });
if (probe.error?.code === 'ENOENT') {
  console.error('The caliber CLI is not on this host\'s PATH.');
  process.exit(1);
}

const sections = COMMANDS.map(({ title, args }) => {
  const r = spawnSync('caliber', args, { cwd, encoding: 'utf8', timeout: 15000 });
  const out = (r.stdout || r.stderr || '').trim();
  return `## ${title}\n\n${out ? '```\n' + out + '\n```' : '_No output._'}`;
});
console.log(`# Caliber\n\n\`${cwd}\`\n\n${sections.join('\n\n')}`);
