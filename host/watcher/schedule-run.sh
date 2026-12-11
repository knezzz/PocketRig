#!/bin/sh
# PocketRig schedules. The app uploads this as ~/.config/pocketrig/schedules/run.sh.
#   run.sh <id>          what the schedule's launchd job runs (and, for a project macOS
#                        guards, the Pocket Rig Scheduler helper after it)
#   run.sh --exec <id> [tmux pane]   inside the tmux pane: becomes the agent
#   run.sh --mirror <id> <socket>    in the normal tmux server: shows a helper run
# Only the id ever goes through tmux. The task is read from <id>.json and handed
# to the CLI as one argument, never through a shell.
set -u
SELF=$(cd "$(dirname "$0")" && pwd)/${0##*/}
DIR=${SELF%/*}

mode=run
case "${1:-}" in --exec) mode=exec; shift ;; --mirror) mode=mirror; shift ;; esac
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

if [ "$mode" = mirror ]; then
  # The helper's run lives in its own tmux server; this pane only shows it, so
  # the app and the watcher find it where every other run is.
  i=0
  until tmux -S "$2" has-session -t =run 2>/dev/null; do
    i=$((i + 1)); [ "$i" -lt 100 ] || exit 1; sleep 0.1
  done
  exec env -u TMUX -u TMUX_PANE tmux -u -S "$2" attach-session -t =run
fi

agent=$(get agent)
folder=$(get folder)
case "$folder" in
  '~') folder=$HOME ;;
  '~/'*) folder="$HOME/${folder#??}" ;;
esac

if [ "$mode" = exec ]; then
  # cd here, not tmux -c, which expands #(...) in a folder's name.
  cd "$folder" || exit 1
  # In a helper run, tmux (and the watcher's hooks) are told about the mirror
  # pane, which is the one the app can read and type into.
  [ -n "${2:-}" ] && export TMUX="$2" TMUX_PANE="${3:-}"
  task=$(get task)
  case "$agent" in
    claude) exec claude -- "$task" ;;
    codex) exec codex -- "$task" ;;
  esac
  exit 64
fi

now=$(date +%Y-%m-%dT%H:%M)
record() { printf '%s %s\n' "$now" "$1" >"$DIR/$id.last.tmp" && mv -f "$DIR/$id.last.tmp" "$DIR/$id.last"; }
# The session the job opens for a helper run, which becomes its mirror (see the handover below).
hold="pocketrig-hold-$id"
drop_hold() { [ -z "${POCKETRIG_HELPER:-}" ] || tmux kill-session -t "=$hold" 2>/dev/null; }
stop() { record "$1"; drop_hold; exit 0; }

# macOS asks about Documents, Desktop and Downloads in the name of the process
# responsible for the read. The helper gives that a name of its own: with it
# installed, hand the run over. It runs this script again, as its child.
guarded=
case "$folder/" in "$HOME"/Documents/*|"$HOME"/Desktop/*|"$HOME"/Downloads/*) guarded=1 ;; esac
helper="$HOME/Library/Application Support/PocketRig/Pocket Rig Scheduler.app"
if [ -n "$guarded" ] && [ -z "${POCKETRIG_HELPER:-}" ] && [ -d "$helper" ]; then
  # The helper must never be what starts the normal tmux server: everything
  # opened in it afterwards would count as the helper's too. A server that is up
  # now can be empty and gone a moment later, so the job, which is not the
  # helper, always opens the session the helper will turn into the mirror.
  tmux kill-session -t "=$hold" 2>/dev/null
  tmux -u new-session -d -s "$hold" -x 120 -y 40 sleep 600 || stop 'Failed: tmux could not start'
  open -n -g "$helper" --args "$id" ||
    { tmux kill-session -t "=$hold" 2>/dev/null; stop 'Failed: the scheduler helper did not open; save the schedule again'; }
  exit 0
fi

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
asks="Failed: macOS needs your OK for $(get folder). Press Run now while at that Mac and click Allow. If it doesn't ask, turn on Pocket Rig Scheduler in System Settings, Privacy & Security, Files and Folders."
blocked() {
  [ -n "${POCKETRIG_HELPER:-}" ] && stop "$asks"
  [ -n "$guarded" ] &&
    stop "Failed: macOS blocked access to $(get folder). Move the project out of Documents, Desktop and Downloads, or update PocketRig and save the schedule again."
  stop "Failed: macOS blocked access to $(get folder) for scheduled runs"
}
if [ -n "${POCKETRIG_HELPER:-}" ]; then
  # An unanswered question holds the read. Say what to do at once, then give it
  # a while: someone at the Mac may be about to click Allow.
  ls -A "$folder" >/dev/null 2>&1 &
  reading=$!
  i=0
  while kill -0 "$reading" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -eq 30 ] && record "$asks"
    [ "$i" -lt "${POCKETRIG_ASK_TICKS:-1200}" ] || { kill "$reading" 2>/dev/null; stop "$asks"; }
    sleep 0.1
  done
  wait "$reading" || blocked
else
  ls -A "$folder" >/dev/null 2>&1 || blocked
fi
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

# The previous run: an interactive agent never exits, so one that is idle at its
# prompt is closed before the new one starts. One still working or waiting for the
# person stays, and this run is skipped. Only the watcher's loose.json says "idle";
# with no word on it (Codex, no watcher), an open session counts as busy.
# Prints the Claude session ids in tmux session $1 when every one of them is idle.
idle_claude() {
  osascript -l JavaScript -e 'function run(a) {
      ObjC.import("Foundation");
      const s = $.NSString.stringWithContentsOfFileEncodingError(a[0], $.NSUTF8StringEncoding, null);
      const r = JSON.parse(ObjC.unwrap(s) || "[]").filter((x) => x.tmux === a[1]);
      return r.every((x) => x.activity === "idle" && !x.waiting) ? r.map((x) => x.id).join(" ") : "";
    }' "$HOME/.config/pocketrig/loose.json" "$1" 2>/dev/null
}
# "Idle" there only means the last turn ended, and may be stale. So right before
# closing: nobody is attached, and the screen itself shows Claude's empty input box,
# with no draft, dialog, work in progress or background shell (Claude Code 2.1).
untouched() {
  [ "$(tmux display-message -p -t "=$1:" '#{session_attached}' 2>/dev/null)" = 0 ] || return 1
  # A phone leaves the window narrow, where the footer is cut off: widen it
  # (nobody is looking), hand sizing back, and let Claude redraw.
  if [ "$(tmux display-message -p -t "=$1:" '#{window_width}' 2>/dev/null)" -lt 100 ] 2>/dev/null; then
    tmux resize-window -t "=$1:" -x 120 -y 40 2>/dev/null; tmux set-window-option -u -t "=$1:" window-size 2>/dev/null
    sleep 2
  fi
  tmux -u capture-pane -p -e -t "=$1:" 2>/dev/null | perl -CSD -e '
    my $s = do { local $/; <STDIN> };
    $s =~ s/\e\[2m[^\e\n]*//g;  # greyed text in an empty box is a suggestion, not a draft
    $s =~ s/\e\[[0-9;]*m//g;
    my @l = split /\n/, $s;
    my @rule = grep { $l[$_] =~ /^\x{2500}{10}/ } 0 .. $#l;
    exit 1 unless @rule >= 2;
    my ($top, $end) = @rule[-2, -1];
    exit 1 unless $end == $top + 2 && $l[$top + 1] =~ /^\x{276f}[\s\x{a0}]*$/;
    exit(join("\n", @l[$end + 1 .. $#l]) =~ /esc to interrupt|\d+ (shell|agent|task|monitor)/ ? 1 : 0);
  '
}
closed=
prev=$(head -n 1 "$DIR/$id.session" 2>/dev/null)
# Only a name this job made (sched-<id>-<14 digits>) can ever be closed, and tmux's
# "=" matches it exactly.
stamp=${prev#"sched-$id-"}
case "$stamp" in *[!0-9]*) stamp= ;; esac
if [ "$stamp" != "$prev" ] && [ ${#stamp} -eq 14 ] && tmux has-session -t "=$prev" 2>/dev/null; then
  ids=$(idle_claude "$prev")
  [ -n "$ids" ] || stop 'Skipped: the previous run is still working or needs you'
  untouched "$prev" || stop 'Skipped: the previous run is still open'
  tmux kill-session -t "=$prev" 2>/dev/null || stop 'Skipped: the previous run could not be closed'
  # A helper run's own server goes with it.
  [ -S "$DIR/$id.$stamp.sock" ] && tmux -S "$DIR/$id.$stamp.sock" kill-server 2>/dev/null
  closed=', closed the previous run'
  # A killed Claude may not say it ended, so tell the watcher, as the app's Kill does.
  for c in $ids; do
    case "$c" in *[!A-Za-z0-9_-]*) continue ;; esac
    printf 'header = "Authorization: Bearer %s"\n' "$(cat "$HOME/.config/pocketrig/answer-token" 2>/dev/null)" |
      curl -s -m 2 -K - -X POST "http://127.0.0.1:${POCKETRIG_ANSWER_PORT:-7434}/hook" -H 'Content-Type: application/json' \
        -d "{\"session_id\":\"$c\",\"hook_event_name\":\"SessionEnd\"}" >/dev/null 2>&1
  done
fi

name="sched-$id-$(date +%Y%m%d%H%M%S)"
if [ -z "${POCKETRIG_HELPER:-}" ]; then
  tmux -u new-session -d -s "$name" -x 120 -y 40 /bin/sh "$SELF" --exec "$id" || stop 'Failed: tmux could not start'
  printf '%s\n' "$name" >"$DIR/$id.session"
  record "Started$closed"
  exit 0
fi

# A run added to the running tmux server would not count as the helper's, so it
# gets a server of its own, started from here, and a mirror session in the normal
# one under the usual name.
sock="$DIR/$id.${name##*-}.sock"
# The job's session becomes the mirror: nothing here opens a session in the normal
# server, so if that one is gone there is no run.
pane=$(tmux list-panes -s -t "=$hold" -F '#{pane_id}' 2>/dev/null | head -n 1)
[ -n "$pane" ] && tmux rename-session -t "=$hold" "$name" 2>/dev/null ||
  stop 'Failed: the tmux session for this run closed while it started. Press Run now.'
tmux respawn-pane -k -t "$pane" /bin/sh "$SELF" --mirror "$id" "$sock" ||
  { tmux kill-session -t "=$name" 2>/dev/null; stop 'Failed: tmux could not start'; }
# As tmux writes TMUX: socket, server, session number (without its "$").
seen=$(tmux display-message -p -t "$pane" '#{socket_path},#{pid},#{session_id}')
seen="${seen%,*},${seen##*,?}"
tmux -u -S "$sock" -f /dev/null new-session -d -s run -x 120 -y 40 /bin/sh "$SELF" --exec "$id" "$seen" "$pane" \; \
  set-option -g status off \; set-option -g prefix None ||
  { tmux kill-session -t "=$name" 2>/dev/null; stop 'Failed: tmux could not start'; }
# What the app reads off the mirror pane, where tmux shows only itself: which
# agent runs and where (so it is listed without the watcher's hook), and its
# process (so "is this agent in this tmux session" checks find it).
tmux set-option -p -t "$pane" @pocketrig_agent "$agent"
tmux set-option -p -t "$pane" @pocketrig_cwd "$folder"
tmux set-option -p -t "$pane" @pocketrig_pid "$(tmux -S "$sock" display-message -p -t =run: '#{pane_pid}')"
printf '%s\n' "$name" >"$DIR/$id.session"
record "Started$closed"
# The helper must outlive the run. Closing the mirror ends the run.
while tmux -S "$sock" has-session -t =run 2>/dev/null; do
  tmux has-session -t "=$name" 2>/dev/null || { tmux -S "$sock" kill-server 2>/dev/null; break; }
  sleep "${POCKETRIG_POLL:-5}"
done
rm -f "$sock"
