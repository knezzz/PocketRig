# Pocket Rig plugins

A plugin adds tabs to Pocket Rig screens. It is a **folder on the host** with a `plugin.json`. The app cannot download
code: it runs your command on the host over SSH and renders what the command prints.

```
~/.config/pocketrig/plugins/<id>/
  plugin.json
  anything.mjs      # whatever the tabs run
```

First-party plugins live in this repo under `plugins/<id>/`:

- `artifacts`: documents the agent wrote and pages Claude published, from `PR_TRANSCRIPT`.
- `plannotator`: the plan review Plannotator has open on the host, over Tailscale.
- `caliber`: the repo's Caliber project as a page styled like the app: one list of PRDs by status, each a row (status, delivery, score, rig and PR) that unfolds to tech specs, plans, work, check and ACs;
  on a rig, the one PRD it matches; on a project, the branches, rigs and PRs working on each PRD. A tap opens the PRD, tech spec or plan in the tab, with its
  state and its comment threads where they are anchored; comment, reply and resolve from there (`act`). Local files; Caliber data with the plugin's token.

## plugin.json

```json
{
  "id": "artifacts",
  "name": "Artifacts",
  "description": "Documents the agent wrote and pages Claude published.",
  "version": "1",
  "tabs": [
    { "id": "list", "title": "Artifacts", "on": ["agent", "rig"], "render": "files", "run": "node artifacts.mjs" }
  ]
}
```

| Field | Meaning |
|---|---|
| `id` | Folder name and identity. Lowercase letters, digits, `-`. A host cannot have two plugins with one id. |
| `name`, `description`, `version` | Shown in Settings › Plugins and on the install confirmation. |
| `tabs[].id` | Unique within the plugin. |
| `tabs[].title` | The tab's label. Keep it short. |
| `tabs[].on` | Any of `agent` (the agent's panels, opened from chat), `rig`, `project`, `host`. |
| `tabs[].render` | `markdown`, `html`, `files` or `url` (below). |
| `tabs[].run` | Shell command, run over SSH as `cd <plugin dir> && <run>`. |
| `tabs[].url` | For `render: "url"` without `run`: the page, e.g. `"http://{address}:19432/"`. |
| `tabs[].act` | For `render: "html"`, optional: a shell command the page can ask the app to run (below). |

## What `run` gets

- **Environment** (unset values are empty, all shell-quoted): `PR_HOST` (host name), `PR_SCREEN`
  (`agent|rig|project|host`), `PR_RIG`, `PR_PROJECT` (project path), `PR_CWD` (the agent's working directory),
  `PR_SESSION` (seat session name or loose-agent id), `PR_TRANSCRIPT` (the agent's transcript path, when the app knows it).
- **Limits:** 20 s timeout, 256 KB of output. After 20 s the command and everything it started are killed. A file the
  command writes is not limited.
- **Long-lived servers detach themselves.** When your command exits, anything it left running that still holds its
  stdout or stderr no longer holds the tab: the tab shows what was printed by then and the rest is lost. A server must
  start itself detached with its own redirects, e.g. `nohup node server.mjs >server.log 2>&1 </dev/null &` (or `setsid`
  where the host has it), then print its address and exit.
- **Result:** exit code 0 and stdout is rendered. Empty stdout shows "Nothing here yet". Exit code other than 0 shows
  the last lines of stderr as the error, so put the reason there ("No plan review is open").
- Use Node 22 with no dependencies (like `host/watcher`), or any command the host has.

## Renders

| `render` | stdout is | The app shows |
|---|---|---|
| `markdown` | Markdown | The app's Markdown view. |
| `html` | An HTML page | The page, like the file viewer shows one; it cannot navigate away. |
| `files` | JSON: `[{"path":"/abs/file","title":"…"}, {"url":"https://…","title":"…"}]` | Cards. A `path` opens in the file viewer (read over SSH), a `url` opens in the browser. `title` is optional. |
| `url` | The page's address on the first line, or no `run` and the tab's `url` | A web view. Navigation stays on that origin; other links open in the browser. `{address}` is the host's Tailscale address. |

## Requests from the page (`act`)

An html tab with `act` can ask the app to run that command and get what it prints, without reloading: to load more than fits
in 256 KB, or to do something the person asked for on the page (post a comment).

```js
// in the page; window.PocketRig exists only when the tab has `act`
window.pocketRigReply = (r) => { /* r = {id, ok: true, text} or {id, ok: false, error} */ };
window.PocketRig.postMessage(JSON.stringify({ id: 'r1', action: 'comment', args: { key: 'pop-ups', body: 'Why?' } }));
```

- The app runs `cd <plugin dir> && <act>` over SSH with the tab's environment plus `PR_ACTION` (the action, a plain name:
  lowercase letters, digits, `.`, `_`, `-`) and `PR_ARGS` (the args object as JSON, at most 32 KB). Same frame and limits as
  `run`: 20 s, 256 KB, `PR_SECRET_FILE`.
- Exit 0: stdout goes back as `text`. Otherwise the last lines of stderr go back as `error`. Every request with an id gets one
  answer; at most 4 run at once, more are answered "Busy, try again."
- The page asks; the plugin decides. Check `PR_ACTION` and every argument in the command, and only do what that page's
  buttons offer: the request comes from the page, not from the person.

## Test a tab on your Mac

Run the tab's command the way the app does, with the same variables:

```sh
cd plugins/artifacts
PR_HOST=mini PR_SCREEN=agent PR_CWD=$PWD PR_TRANSCRIPT=$HOME/.claude/projects/<project>/<session>.jsonl sh -c 'node artifacts.mjs'
```

Check the output matches the render (`… | node -e 'JSON.parse(require("fs").readFileSync(0))'` for `files`), that an
empty case prints nothing, and that a failure exits non-zero with a reason on stderr. Each first-party script also has
`--self-test` where there is logic to check.

## Install

- **Drop the folder** into `~/.config/pocketrig/plugins/` on the host. The app finds it on the next refresh.
- **Git URL:** the app runs `git clone --depth 1 <url> ~/.config/pocketrig/plugins/<id>`, after showing the tabs and `run`
  commands for you to confirm. Keep `plugin.json` at the repository root.
- **Built-in catalog:** the first-party plugins in this folder.

A plugin's `run` commands run on the host as you. Read them before you install one.

## Not possible (yet)

Code inside the app, and a public registry.
