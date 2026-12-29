#!/bin/sh
# What keeps a sandbox awake (sandbox/activity.sh): what its terminals show, what jcode's own records say of its
# agents, a silent command, and somebody who uses a demo's link. With a pretend ss, ip, ps, stat and sleep, and a
# clock of its own. Makes no sandbox and reaches nothing outside.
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
# number, written every so many seconds and read every so many (0 is never), and the program in front, which is
# process 1000 and the terminal's number. "stat" says by these when a terminal was written and read, and "ps" what
# is in front. A file's own time is the one $T/times gives it, and a file with none is not there.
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
  if [ "$format" = "%n %X %Y" ]; then
    awk -v f="$f" -v n="${f##*/}" -v tick="$tick" \
      '$1 == n { print f, ($3 > 0 ? int(tick / $3) : 0), ($2 > 0 ? int(tick / $2) : 0) }' "$T/screens"
  else
    t=$(awk -v f="$f" '$1 == f { print $2 }' "$T/times")
    [ -n "$t" ] || exit 1
    if [ "$format" = %Y ]; then echo "$t"; else echo "$t $t"; fi
  fi
done
EOF
cat >"$tmp/bin/ps" <<'EOF'
#!/bin/sh
awk -v n="${2#pts/}" '$1 == n { print 900 + n, "Ss", "bash"; print 1000 + n, "S+", $4 }' "$T/screens"
EOF
chmod +x "$tmp/bin/"*

# hold <case> <bash that plays rounds>. "conn <local> <peer> <bytes>" adds a connection, "round <seconds>" lets time
# pass, 20 seconds a round, with nothing else changing, and "is" checks HOLD.
# For what is at work: "screen <number> <written every> <read every> <program>" is a terminal, "look" a round of
# looking at them, "later <seconds>" lets time pass, and "work <why>" and "still" check what the round says.
# "talk <name>" is a conversation of the jcode in terminal 0, whose server is process 700, and "said <name> <who>
# <kind> <when>" the last message in its journal. "runs <name> <its jcode> <since>" puts it on jcode's list of the
# conversations in a turn. "job <name> <status> <wakes> <its jcode> <when it last spoke> [conversation]" is a job of
# jcode's, and "alarm <when>" a wake it has set for later.
hold() {
  # shellcheck disable=SC2016
  env T="$tmp" C="$tmp" BOOT_ID="$tmp/boot" HERE="$here" PATH="$tmp/bin:$PATH" \
    PTS="$tmp/pts" JOBS="$tmp/jobs" PROC="$tmp/proc" JCODE="$tmp/jcode" "$new" -c '
    . "$HERE/providers/boat/visits.sh"; . "$HERE/sandbox/activity.sh"
    now=100000 busy=100000
    : >"$T/conns"; : >"$T/open"
    echo 0 >"$T/tick"; : >"$T/screens"; : >"$T/times"
    rm -rf "$T/pts" "$T/jobs" "$T/proc" "$T/jcode"
    mkdir -p "$T/pts" "$T/jobs" "$T/proc" "$T/jcode/active_pids" "$T/jcode/client_sessions" "$T/jcode/sessions"
    conn() { grep -v " $1 $2 " "$T/conns" >"$T/c"; echo "ESTAB 0 0 $1 $2 cubic bytes_received:$3 x" >>"$T/c"; mv "$T/c" "$T/conns"; }
    round() { local i; for ((i = 0; i < $1; i += 20)); do now=$((now + 20)); hold "$now" "$busy"; done; }
    front() { printf "block:1\037%s\037/web\037%s\037%s\037\n" "$1" "$2" "$3" >"$T/open"; }
    is() { [ "$HOLD" = "$1" ] || { echo "HOLD is \"$HOLD\" and not \"$1\", at $((now - 100000)) s" >&2; exit 1; }; }
    when() { grep -v "^$1 " "$T/times" >"$T/s"; echo "$1 $2" >>"$T/s"; mv "$T/s" "$T/times"; }
    screen() { grep -v "^$1 " "$T/screens" >"$T/s"; echo "$*" >>"$T/s"; mv "$T/s" "$T/screens"; : >"$T/pts/$1"; }
    look() { look_at_terminals 20; }
    later() { now=$((now + $1)); }
    work() { at_work 20 "$now" && [ "$BUSY_WHY" = "$1" ] || { echo "at work is \"$BUSY_WHY\" and not \"$1\", at second $(cat "$T/tick")" >&2; exit 1; }; }
    still() { ! at_work 20 "$now" || { echo "at work ($BUSY_WHY), at second $(cat "$T/tick")" >&2; exit 1; }; }
    talk() { echo 700 >"$T/jcode/active_pids/$1"; echo "$1" >"$T/jcode/client_sessions/1000"; mkdir -p "$T/proc/700" "$T/proc/1000"; }
    said() {
      printf "{\"meta\":{},\"append_messages\":[{\"role\":\"%s\",\"content\":[{\"type\":\"%s\"}]}]}\n" "$2" "$3" >>"$T/jcode/sessions/$1.journal.jsonl"
      when "$T/jcode/sessions/$1.journal.jsonl" "$4"
    }
    job() {
      printf "{\n  \"task_id\": \"%s\",\n  \"status\": \"%s\",\n  \"wake\": %s,\n  \"owner_pid\": %s,\n  \"session_id\": \"%s\"\n}\n" "$1" "$2" "$3" "$4" "${6:--}" >"$T/jobs/$1.status.json"
      : >"$T/jobs/$1.output"
      when "$T/jobs/$1.status.json" "$5"; when "$T/jobs/$1.output" "$5"
    }
    runs() { mkdir -p "$T/jcode/streaming_pids" "$T/proc/$2"; echo "$2" >"$T/jcode/streaming_pids/$1"; when "$T/jcode/streaming_pids/$1" "$3"; }
    alarm() { mkdir -p "$T/jcode/ambient"; jq -n --argjson t "$1" "[{scheduled_for: (\$t | todate | sub(\"Z\$\"; \".027136Z\"))}]" >"$T/jcode/ambient/queue.json"; }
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

# What is at work. A shell or a program: what its terminal shows.
hold "a shell or a program: one word, said or heard, counts" '
  screen 0 0 0 bash; look; still
  screen 0 19 0 bash; look; work terminal
  screen 1 0 0 pnpm; look; work terminal
  rm "$T/pts/0"; look; still
  screen 1 0 17 pnpm; look; work terminal'
hold "a terminal that is closed is forgotten" '
  screen 0 1 0 bash; look; work terminal
  rm "$T/pts/0"; look; still'

# jcode draws its screen whether it works or not, so its own records decide. These jcodes keep no list of their
# turns, so their journals say it.
hold "a jcode that waits for you: what it draws is not work, however often" '
  talk a; said a assistant text 100000
  screen 0 4 40 jcode; look; still; look; still
  screen 0 1 40 jcode; look; still'
hold "a jcode at work, by its own journal: a tool runs, or the model is answering" '
  talk a; screen 0 4 0 jcode
  said a assistant tool_use 100000; look; work turn
  said a user tool_result 100010; look; work turn
  said a user text 100020; look; work turn
  said a assistant text 100030; look; still'
hold "a turn with no sign of life for half an hour is over, unless a job of its own conversation still speaks" '
  talk a; screen 0 4 0 jcode
  said a assistant tool_use 100000
  later 1780; look; work turn
  later 40; look; still
  job other running false 700 $((now - 60)) b; look; still
  job tests running false 700 $((now - 60)) a; look; work turn'
hold "the terminal answers a waiting jcode now and then, and that is not you" '
  talk a; said a assistant text 100000
  screen 0 4 9 jcode; look; still'
hold "you, typing to a jcode that waits" '
  talk a; said a assistant text 100000
  screen 0 4 0 jcode; look; still
  screen 0 4 5 jcode; look; work terminal'
hold "a jcode whose records are not there, and another agent: what the terminal shows counts, as before" '
  screen 0 4 0 jcode; look; work terminal
  rm "$T/pts/0"; screen 1 4 0 claude; look; work terminal'
hold "a jcode with a file of its conversation and no journal of it: what the terminal shows counts, as before" '
  echo a >"$T/jcode/client_sessions/1000"; mkdir -p "$T/proc/1000"; : >"$T/jcode/sessions/a.json"
  screen 0 4 0 jcode; look; work terminal'
hold "a journal that cannot be read is a turn that is not over" '
  talk a; screen 0 0 0 jcode
  echo "{not json" >"$T/jcode/sessions/a.journal.jsonl"; when "$T/jcode/sessions/a.journal.jsonl" 100000
  look; work turn'
hold "a conversation whose jcode is gone" '
  talk a; said a assistant tool_use 100000; rmdir "$T/proc/700" "$T/proc/1000"
  screen 0 0 0 bash; look; still'
hold "a conversation with no terminal counts too" '
  echo 700 >"$T/jcode/active_pids/b"; mkdir -p "$T/proc/700"; said b assistant tool_use 100000
  look; work turn'

# jcode's own list of the conversations in a turn. Where it keeps one, the list decides and the journal does not.
hold "a jcode that keeps a list of its turns: on the list is at work, and off it is not" '
  talk a; screen 0 4 0 jcode
  runs a 700 100000; look; work turn
  rm "$T/jcode/streaming_pids/a"; said a assistant tool_use 100000; look; still'
hold "a turn on the list whose jcode is gone, and one with no sign of life for half an hour" '
  talk a; screen 0 4 0 jcode
  runs a 701 100000; rmdir "$T/proc/701"; look; still
  runs a 700 100000; later 1900; look; still
  said a user tool_result $((now - 30)); look; work turn'
hold "a wake set for later counts for the half hour before it" '
  talk a; mkdir -p "$T/jcode/streaming_pids"
  alarm $((now + 600)); look; work later
  alarm $((now + 3600)); look; still
  alarm $((now - 60)); look; still'

# A job of jcode's. Its jcode is process 700.
hold "a job that wakes its agent, with the turn over: half an hour after its last word" '
  talk a; said a assistant text 100000
  job watch running true 700 100000
  later 1780; look; work job
  later 40; look; still
  job watch running true 700 $((now - 20)); look; work job'
hold "a job that wakes its agent counts by its own words, not by those of a job that wakes nobody" '
  talk a; said a assistant text 100000
  job watch running true 700 100000 a
  later 1900
  job demo running false 700 $((now - 5)) a; look; still
  job watch running true 700 $((now - 5)) a; look; work job'
hold "a job that wakes nobody, one that ended, and one whose jcode is gone" '
  talk a; said a assistant text 100000
  job a running false 700 100000; look; still
  job a completed true 700 100000; look; still
  job a running true 701 100000; look; still
  job a running true 700 100000; look; work job'
