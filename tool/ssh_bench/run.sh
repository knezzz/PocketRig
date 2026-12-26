#!/bin/sh
# Measures the app's SSH code against a throwaway sshd on this machine, behind a proxy that adds a round trip.
#   tool/ssh_bench/run.sh [checkout] [rtt ms]        BENCH_ONLY=tiles,chats limits it;
#   BENCH_FILE=ssh_check.dart runs the checks instead of the measurements
# Linux or macOS, needs sshd, ssh-keygen, tmux, node, python3 and flutter. Nothing outside a temp folder is touched; it logs in as
# you, with a key made for the run.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
checkout=${1:-$(cd "$here/../.." && pwd)}
rtt=${2:-60}
base=${BENCH_BASE_PORT:-22300}
sshd=$(command -v sshd || echo /usr/sbin/sshd)
d=$(mktemp -d)
bench_test=$checkout/test/zz_ssh_bench_test.dart
tm() { TMUX_TMPDIR=$d tmux "$@"; }
cleanup() {
  [ -f "$d/sshd.pid" ] && kill "$(cat "$d/sshd.pid")" 2>/dev/null
  [ -n "${proxy:-}" ] && kill "$proxy" 2>/dev/null
  tm kill-server 2>/dev/null
  rm -rf "$d" "$bench_test"
}
trap cleanup EXIT INT TERM
ssh-keygen -q -t ed25519 -N '' -f "$d/id"
ssh-keygen -q -t ed25519 -N 'pass phrase' -f "$d/idp"
ssh-keygen -q -t ed25519 -N '' -f "$d/hostkey"
cat "$d/id.pub" "$d/idp.pub" > "$d/auth"
cat > "$d/config" <<C
Port $((base))
ListenAddress 127.0.0.1
HostKey $d/hostkey
AuthorizedKeysFile $d/auth
PidFile $d/sshd.pid
StrictModes no
UsePAM no
PermitRootLogin yes
PasswordAuthentication no
SetEnv TMUX_TMPDIR=$d
MaxSessions ${BENCH_MAX_SESSIONS:-10}
Subsystem sftp internal-sftp
C
python3 - "$d" <<'P'
import json, random, sys
random.seed(1)
words = ["".join(random.choice("abcdefghijklmnopqrstuvwxyz") for _ in range(random.randint(2, 10))) for _ in range(4000)]
def log(path, size):
    with open(path, "w") as f:
        n = 0
        while n < size:
            n += f.write(json.dumps({"type": "assistant", "uuid": "%032x" % random.getrandbits(128), "cwd": "/home/me/code/app",
                "timestamp": "2026-01-01T10:00:00Z", "message": {"role": "assistant", "content": [
                {"type": "text", "text": " ".join(random.choice(words) for _ in range(random.randint(20, 600)))}]}}) + "\n")
log(sys.argv[1] + "/log5.jsonl", 5000000)
for i in range(1, 13):
    log(sys.argv[1] + "/chat%d.jsonl" % i, 200000)
P
"$sshd" -f "$d/config" -E "$d/sshd.log"
node "$here/proxy.mjs" $((base + 1)) $((base)) "$rtt" $((base + 2)) &
proxy=$!
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do tm new-session -d -s "bench$i" -x 100 -y 30 'echo READY; exec sleep 100000'; done
cp "$here/${BENCH_FILE:-ssh_bench.dart}" "$bench_test"
cd "$checkout"
sed -i.bak "s/sshUser: 'root'/sshUser: '$(id -un)'/" "$bench_test" && rm -f "$bench_test.bak"
BENCH_DIR=$d BENCH_PORT=$((base + 1)) BENCH_CONTROL=$((base + 2)) flutter test --no-pub "$bench_test" 2>&1 | grep -E 'RESULT|\[E\]|rror|assed|ailed|Expected|Actual|never:' || true
