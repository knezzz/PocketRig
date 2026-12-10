#!/bin/sh
# PocketRig schedules. The app uploads this as ~/.config/pocketrig/schedules/run.sh.
#   run.sh <id>          what the schedule's launchd job runs
#   run.sh --exec <id>   inside the tmux pane: becomes the agent
# Only the id ever goes through tmux. The task is read from <id>.json and handed
# to the CLI as one argument, never through a shell.
set -u
SELF=$(cd "$(dirname "$0")" && pwd)/${0##*/}
DIR=${SELF%/*}

mode=run
[ "${1:-}" = --exec ] && { mode=exec; shift; }
id=${1:-}
case "$id" in ''|*[!A-Za-z0-9_-]*) exit 64 ;; esac
J="$DIR/$id.json"
[ -f "$J" ] || exit 0
get() { plutil -extract "$1" raw -o - "$J" 2>/dev/null; }

# The person's own PATH (node, their tools): launchd's and tmux's lack it. perl's
# alarm ends a login file that waits for input: macOS has no `timeout`.
p=$(perl -e 'alarm shift; exec @ARGV' 10 "${SHELL:-/bin/zsh}" -lic 'printf "\n%s" "$PATH"' </dev/null 2>/dev/null | tail -n 1)
case "$p" in */*) PATH="$p" ;; esac
PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"
export PATH
export LANG="${LANG:-en_US.UTF-8}"

agent=$(get agent)
folder=$(get folder)
case "$folder" in
  '~') folder=$HOME ;;
  '~/'*) folder="$HOME/${folder#??}" ;;
esac

if [ "$mode" = exec ]; then
  # cd here, not tmux -c, which expands #(...) in a folder's name.
  cd "$folder" || exit 1
  task=$(get task)
  case "$agent" in
    claude) exec claude -- "$task" ;;
    codex) exec codex -- "$task" ;;
  esac
  exit 64
fi

now=$(date +%Y-%m-%dT%H:%M)
record() { printf '%s %s\n' "$now" "$1" >"$DIR/$id.last.tmp" && mv -f "$DIR/$id.last.tmp" "$DIR/$id.last"; }
stop() { record "$1"; exit 0; }

# "Run now" leaves this marker, holding when, and kicks the same job. One that
# nothing picked up is stale and doesn't count.
asked=$(head -n 1 "$DIR/$id.now" 2>/dev/null)
rm -f "$DIR/$id.now"
case "$asked" in ''|*[!0-9]*) asked=0 ;; esac
if [ $(( $(date +%s) - asked )) -gt 60 ]; then
  # launchd runs a job it slept through once on wake: find the time it was for
  # (the last allowed day at "at") and give up if that was over 2 hours ago.
  at=$(get at)
  h=${at%:*} m=${at#*:}
  clock=$(date '+%u %H %M')
  set -- $clock
  today=$1
  mins=$(( ${2#0} * 60 + ${3#0} - (${h#0} * 60 + ${m#0}) ))
  count=$(get days) || count=0
  days=' '
  i=0
  while [ "$i" -lt "${count:-0}" ]; do days="$days$(get "days.$i") "; i=$((i + 1)); done
  back=0
  while [ "$back" -le 7 ]; do
    day=$(( (today - 1 - back + 14) % 7 + 1 ))
    if [ "$days" = ' ' ] || [ "${days#* $day }" != "$days" ]; then
      [ "$back" -gt 0 ] || [ "$mins" -ge 0 ] && break
    fi
    back=$((back + 1))
  done
  [ $(( back * 1440 + mins )) -le 120 ] || stop "Skipped: computer was asleep at $at"
fi

[ -d "$folder" ] || stop 'Failed: folder not found'
# macOS can keep a launchd job out of Documents and the like. Then git can't say
# where the repository is, and the trust check below would guess: don't start.
blocked() { stop "Failed: macOS blocked access to $(get folder) for scheduled runs"; }
ls -A "$folder" >/dev/null 2>&1 || blocked
folder=$(cd "$folder" && pwd -P) || blocked
top=$(git -C "$folder" rev-parse --show-toplevel 2>/dev/null) || top=
main=
if [ -n "$top" ]; then
  main=$(git -C "$folder" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || blocked
else
  d=$folder
  while [ -n "$d" ]; do
    [ -e "$d/.git" ] && blocked
    d=${d%/*}
  done
fi

# Never trust a folder for the person: a run there would sit at the question
# with no Needs you.
case "$agent" in
  claude)
    command -v claude >/dev/null 2>&1 || stop 'Failed: Claude Code is not installed'
    # As Claude Code 2.1 does: a folder's trust covers its subfolders but not a
    # repository inside it, and a repository's covers its linked worktrees.
    osascript -l JavaScript -e 'function run(a) {
        ObjC.import("Foundation");
        const s = $.NSString.stringWithContentsOfFileEncodingError(a[0], $.NSUTF8StringEncoding, null);
        const p = JSON.parse(ObjC.unwrap(s) || "{}").projects || {};
        const ok = (d) => p[d] && p[d].hasTrustDialogAccepted;
        for (let d = a[1]; d; d = d.slice(0, d.lastIndexOf("/"))) {
          if (ok(d)) return "yes";
          if (d === a[2]) break;
        }
        return ok(a[3]) ? "yes" : "no";
      }' "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json" "$folder" "$top" "${main%/.git}" 2>/dev/null | grep -qx yes ||
      stop "Failed: Claude hasn't been opened in this folder yet; open it there once"
    ;;
  codex)
    command -v codex >/dev/null 2>&1 || stop 'Failed: Codex is not installed'
    codex login status >/dev/null 2>&1 || stop 'Failed: Codex is not signed in'
    # Codex keeps trust for the folder itself or its repository.
    A="$folder" B="${top:-$folder}" awk '
      /^\[/ { on = ($0 == "[projects.\"" ENVIRON["A"] "\"]" || $0 == "[projects.\"" ENVIRON["B"] "\"]") }
      on && /^trust_level *= *"trusted"/ { found = 1 }
      END { exit !found }' "${CODEX_HOME:-$HOME/.codex}/config.toml" 2>/dev/null ||
      stop "Failed: Codex hasn't been opened in this folder yet; open it there once"
    ;;
  *) stop 'Failed: unknown agent' ;;
esac
command -v tmux >/dev/null 2>&1 || stop 'Failed: tmux is not installed'

# The one rule for the previous run: skip while it is still working or needs the
# person. An interactive agent never exits, so "open" alone would block every
# later run. The watcher's loose.json says when Claude is idle; with no word on
# it (Codex, no watcher), an open session counts as busy.
previous_busy() {
  prev=$(head -n 1 "$DIR/$id.session" 2>/dev/null)
  [ -n "$prev" ] && tmux has-session -t "=$prev" 2>/dev/null || return 1
  ! osascript -l JavaScript -e 'function run(a) {
      ObjC.import("Foundation");
      const s = $.NSString.stringWithContentsOfFileEncodingError(a[0], $.NSUTF8StringEncoding, null);
      const r = JSON.parse(ObjC.unwrap(s) || "[]").filter((x) => x.tmux === a[1]).sort((x, y) => y.at - x.at)[0];
      return r && r.activity === "idle" && !r.waiting ? "idle" : "busy";
    }' "$HOME/.config/pocketrig/loose.json" "$prev" 2>/dev/null | grep -qx idle
}
previous_busy && stop 'Skipped: the previous run is still working or needs you'

name="sched-$id-$(date +%Y%m%d%H%M%S)"
tmux -u new-session -d -s "$name" -x 120 -y 40 /bin/sh "$SELF" --exec "$id" || stop 'Failed: tmux could not start'
printf '%s\n' "$name" >"$DIR/$id.session"
record Started
