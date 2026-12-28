#!/bin/sh
# What keeps a sandbox awake that no terminal shows (sandbox/activity.sh): a silent command, and somebody who uses
# a demo's link. With a pretend ss and ip and a clock of its own. Makes no sandbox and reaches nothing outside.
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
chmod +x "$tmp/bin/"*

# hold <case> <bash that plays rounds>. "conn <local> <peer> <bytes>" adds a connection, "round <seconds>" lets time
# pass, 20 seconds a round, with nothing else changing, and "is" checks HOLD.
hold() {
  # shellcheck disable=SC2016
  env T="$tmp" C="$tmp" BOOT_ID="$tmp/boot" HERE="$here" PATH="$tmp/bin:$PATH" "$new" -c '
    . "$HERE/providers/boat/visits.sh"; . "$HERE/sandbox/activity.sh"
    now=100000 busy=100000
    : >"$T/conns"; : >"$T/open"
    conn() { grep -v " $1 $2 " "$T/conns" >"$T/c"; echo "ESTAB 0 0 $1 $2 cubic bytes_received:$3 x" >>"$T/c"; mv "$T/c" "$T/conns"; }
    round() { local i; for ((i = 0; i < $1; i += 20)); do now=$((now + 20)); hold "$now" "$busy"; done; }
    front() { printf "block:1\037%s\037/web\037%s\037%s\037\n" "$1" "$2" "$3" >"$T/open"; }
    is() { [ "$HOLD" = "$1" ] || { echo "HOLD is \"$HOLD\" and not \"$1\", at $((now - 100000)) s" >&2; exit 1; }; }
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
