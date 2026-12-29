#!/bin/sh
# What keeps a sandbox awake (sandbox/activity.sh): what its terminals show, with an agent in front or not, a silent
# command, a job an agent waits for, and somebody who uses a demo's link. With a pretend ss, ip, ps, stat and sleep,
# and a clock of its own. Makes no sandbox and reaches nothing outside.
# (activity.sh runs in the sandbox, whose bash is a new one. A Mac's own bash is too old for it, so there this
# needs another, and says so when there is none.)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
new=""
for b in bash /opt/homebrew/bin/bash /usr/local/bin/bash; do
  # shellcheck disable=SC2016
  if command -v "$b" >/dev/null 2>&1 && "$b" -c '[ "${BASH_VERSINFO[0]}" -ge 4 ]'; then new=$b; break; fi
done
[ -n "$new" ] || { echo "skipped: needs bash 4 or later"; exit 0; }
mkdir -p "$tmp/bin"
echo now >"$tmp/boot"
printf '#!/bin/sh\necho "1.1.1.1 via 10.0.0.1 dev e src 10.0.0.5 uid 1000"\n' >"$tmp/bin/ip"
# Port 4100 is a demo with a link, 22 is ssh, 3000 an app with no link.
cat >"$tmp/bin/ss" <<'EOF'
#!/bin/sh
case "$1" in
  -ltnH) for a in 0.0.0.0:22 127.0.0.1:4100 10.0.0.5:4100 127.0.0.1:3000; do echo "LISTEN 0 5 $a 0.0.0.0:*"; done ;;
  *) cat "$T/conns" 2>/dev/null ;;
esac
EOF
# The terminals have a clock of seconds, $T/tick, which "sleep" moves. $T/screens has a line per terminal: its
# number, written every so many seconds and read every so many (0 is never), and the program in front with its
# command. "stat" says by these when a terminal was written and read, and "ps" what is in front. A file's own
# time (stat -c %Y) is the one $T/times gives it, and a file with none is not there.
cat >"$tmp/bin/sleep" <<'EOF'
#!/bin/sh
echo $(($(cat "$T/tick") + ${1%.*})) >"$T/tick"
EOF
cat >"$tmp/bin/stat" <<'EOF'
#!/bin/sh
format=$2
shift 2
tick=$(cat "$T/tick")
for f in "$@"; do
  if [ "$format" = %Y ]; then
    t=$(awk -v f="$f" '$1 == f { print $2 }' "$T/times")
    [ -n "$t" ] || exit 1
    echo "$t"
  else
    awk -v f="$f" -v n="${f##*/}" -v tick="$tick" \
      '$1 == n { print f, ($3 > 0 ? int(tick / $3) : 0), ($2 > 0 ? int(tick / $2) : 0) }' "$T/screens"
  fi
done
EOF
cat >"$tmp/bin/ps" <<'EOF'
#!/bin/sh
awk -v n="${2#pts/}" '$1 == n { print "Ss bash -bash"; print "S+", $4, $5 }' "$T/screens"
EOF
chmod +x "$tmp/bin/"*

# hold <case> <bash that plays rounds>. "conn <local> <peer> <bytes>" adds a connection, "round <seconds>" lets time
# pass, 20 seconds a round, with nothing else changing, and "is" checks HOLD. For the terminals: "screen <number>
# <written every> <read every> <program> <command>" is a terminal, "look" a round of looking at them, and "busy" and
# "still" check what that round says. "job <name> <status> <wakes> <pid of its jcode> <time of its last word>" is a
# job of jcode's.
hold() {
  # shellcheck disable=SC2016
  env T="$tmp" C="$tmp" BOOT_ID="$tmp/boot" HERE="$here" PATH="$tmp/bin:$PATH" \
    PTS="$tmp/pts" JOBS="$tmp/jobs" PROC="$tmp/proc" "$new" -c '
    . "$HERE/providers/boat/visits.sh"; . "$HERE/sandbox/activity.sh"
    now=100000 busy=100000
    : >"$T/conns"; : >"$T/open"
    echo 0 >"$T/tick"; : >"$T/screens"; : >"$T/times"
    rm -rf "$T/pts" "$T/jobs" "$T/proc"; mkdir -p "$T/pts" "$T/jobs" "$T/proc"
    conn() { grep -v " $1 $2 " "$T/conns" >"$T/c"; echo "ESTAB 0 0 $1 $2 cubic bytes_received:$3 x" >>"$T/c"; mv "$T/c" "$T/conns"; }
    round() { local i; for ((i = 0; i < $1; i += 20)); do now=$((now + 20)); hold "$now" "$busy"; done; }
    front() { printf "block:1\037%s\037/web\037%s\037%s\037\n" "$1" "$2" "$3" >"$T/open"; }
    is() { [ "$HOLD" = "$1" ] || { echo "HOLD is \"$HOLD\" and not \"$1\", at $((now - 100000)) s" >&2; exit 1; }; }
    screen() { grep -v "^$1 " "$T/screens" >"$T/s"; echo "$*" >>"$T/s"; mv "$T/s" "$T/screens"; : >"$T/pts/$1"; }
    look() { look_at_terminals 20; }
    busy() { terminals_busy 20 || { echo "the terminals are still, at second $(cat "$T/tick")" >&2; exit 1; }; }
    still() { ! terminals_busy 20 || { echo "the terminals are busy, at second $(cat "$T/tick")" >&2; exit 1; }; }
    job() {
      printf "{\n  \"task_id\": \"%s\",\n  \"status\": \"%s\",\n  \"wake\": %s,\n  \"owner_pid\": %s\n}\n" "$1" "$2" "$3" "$4" >"$T/jobs/$1.status.json"
      : >"$T/jobs/$1.output"
      grep -v "/jobs/$1[.]" "$T/times" >"$T/s"
      echo "$T/jobs/$1.status.json $5" >>"$T/s"; echo "$T/jobs/$1.output $5" >>"$T/s"; mv "$T/s" "$T/times"
    }
    '"$2" || { echo "FAIL ($1)" >&2; exit 1; }
  echo "ok ($1)"
}

hold "nothing going on" 'round 600; is ""'
hold "a silent command, for half an hour" '
  front now run "/usr/bin/pnpm test"
  round 1700; is command:pnpm
  round 120; is ""'
hold "an agent that waits, one we do not know, and a command of before the sleep" '
  front now claude abc; round 20; is ""
  front now run "/usr/local/bin/kimi"; round 20; is ""
  front before run "pnpm test"; round 20; is ""'
hold "a shell in a shell waits, and one that runs something does not" '
  for w in bash "bash -l" -zsh "/bin/sh -i" "bash --norc"; do front now run "$w"; round 20; is ""; done
  front now run "bash test/all.sh"; round 20; is command:bash
  front now run "sh -c make"; round 20; is command:sh
  front now run "bash -s"; round 20; is command:bash
  front now run "bash -ls"; round 20; is command:bash
  front now run "bash -lc make"; round 20; is command:bash'
hold "a visit that is over before the next round, whichever end closed first" '
  echo "TIME-WAIT 0 0 10.0.0.5:51000 10.0.0.5:4100" >"$T/conns"
  round 20; is visit; [ "$TRAFFIC" = 1000 ] || { echo "traffic $TRAFFIC" >&2; exit 1; }
  round 20; [ "$TRAFFIC" = 0 ] || { echo "counted twice: $TRAFFIC" >&2; exit 1; }'
hold "both ends of one connection count once" '
  conn 10.0.0.5:51000 10.0.0.5:4100 90000; conn 10.0.0.5:4100 10.0.0.5:51000 700
  round 20; is visit; [ "$TRAFFIC" = 1700 ] || { echo "traffic $TRAFFIC" >&2; exit 1; }
  round 20; [ "$TRAFFIC" = 0 ] || { echo "counted twice: $TRAFFIC" >&2; exit 1; }'
hold "a page that asks for news every 4 or 9 minutes: half an hour at most" '
  for gap in 240 540; do
    b=700; conn 10.0.0.5:4100 10.0.0.5:51000 $b; round 20; is visit
    for ((k = 0; k * gap < 2400; k++)); do b=$((b + 400)); conn 10.0.0.5:4100 10.0.0.5:51000 $b; round $gap; done
    is ""
    : >"$T/conns"; round 1200
  done'
hold "a visit, for ten minutes" '
  round 200
  conn 10.0.0.5:4100 10.0.0.5:51000 700
  round 20; is visit
  round 560; is visit
  round 40; is ""
  conn 10.0.0.5:4100 10.0.0.5:51000 9000
  round 20; is visit'
hold "the app that calls itself, ssh, and a port with no link" '
  conn 127.0.0.1:4100 127.0.0.1:5000 900
  conn 10.0.0.5:22 7.7.7.7:5000 900000
  conn 10.0.0.5:3000 7.7.7.7:5001 900
  conn 10.0.0.5:39000 9.9.9.9:4100 900
  round 20; is ""'
hold "a page left open that asks for news: half an hour, and a click counts again" '
  b=700; conn 10.0.0.5:4100 10.0.0.5:51000 $b; round 20; is visit
  for ((k = 0; k < 85; k++)); do b=$((b + 400)); conn 10.0.0.5:4100 10.0.0.5:51000 $b; round 20; done; is visit
  for ((k = 0; k < 10; k++)); do b=$((b + 400)); conn 10.0.0.5:4100 10.0.0.5:51000 $b; round 20; done; is ""
  b=$((b + 9000)); conn 10.0.0.5:4100 10.0.0.5:51000 $b; round 20; is visit'

# What the terminals show. An agent that waits draws its screen every few seconds, one at work every second.
hold "an agent that waits for you draws its screen now and then, and that is not work" '
  screen 0 4 40 jcode /home/user/.jcode/builds/1/jcode-linux-x86_64.bin
  look; still; look; still; look; still
  screen 0 3 40 jcode /opt/jcode; look; still'
hold "an agent at work draws all the time" '
  screen 0 4 0 jcode /opt/jcode; look; still
  screen 0 1 0 jcode /opt/jcode; look; busy
  screen 0 2 0 claude /usr/bin/claude; look; busy
  screen 0 4 0 claude /usr/bin/claude; look; still'
hold "the terminal answers an agent now and then, and that is not you" '
  screen 0 4 9 jcode /opt/jcode; look; still'
hold "you, typing to an agent" '
  screen 0 4 0 codex /usr/bin/codex; look; still
  screen 0 4 5 codex /usr/bin/codex; look; busy'
hold "an agent we know by the name of its command, and a program that is not one" '
  screen 0 4 0 kimi /usr/local/bin/kimi; look; still
  screen 0 4 0 node /usr/local/bin/server.js; look; busy'
hold "a shell or a program: one word, said or heard, counts" '
  screen 0 0 0 bash -bash; look; still
  screen 0 19 0 bash -bash; look; busy
  screen 1 0 0 pnpm /usr/bin/pnpm; look; busy
  rm "$T/pts/0"; look; still
  screen 1 0 17 pnpm /usr/bin/pnpm; look; busy'
hold "an agent that waits beside a shell: the shell decides" '
  screen 0 4 40 jcode /opt/jcode
  screen 1 0 0 bash -bash
  look; still
  screen 1 15 0 bash -bash; look; busy'
hold "a terminal that is closed is forgotten" '
  screen 0 1 0 bash -bash; look; busy
  rm "$T/pts/0"; look; still'

# A job an agent waits for with its turn over. Its jcode is process 700.
hold "a job that wakes its agent holds like a silent command: half an hour after its last word" '
  mkdir "$T/proc/700"
  job watch running true 700 100000
  round 1780; is job
  round 40; is ""
  job watch running true 700 $((now - 20)); round 20; is job'
hold "a job that wakes nobody, one that ended, and one whose jcode is gone" '
  mkdir "$T/proc/700"
  job a running false 700 100000; round 20; is ""
  job a completed true 700 100000; round 20; is ""
  job a running true 701 100000; round 20; is ""
  job a running true 700 100000; round 20; is job'
hold "a silent command comes first, and a visit before both" '
  mkdir "$T/proc/700"
  job watch running true 700 100000
  front now run "/usr/bin/pnpm test"; round 20; is command:pnpm
  conn 10.0.0.5:4100 10.0.0.5:51000 700; round 20; is visit'
