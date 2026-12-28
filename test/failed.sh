#!/bin/sh
# What New Session's tab does when a sandbox is not made, with pretend boat, onecli, rex, curl and browser
# commands in a pretend home folder. Checks that rex-sandbox's Boat environment is made again when Boat does
# not know it (once, and never one you named), and that a failed tab says so and tries again, opens billing or
# closes, with the door and with plain steps. Python gives the tab its terminal.
# Makes no sandbox, reaches nothing outside and changes nothing in your own config.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bin=$tmp/home/.local/bin
mkdir -p "$bin"

cat >"$bin/boat" <<'EOS'
#!/bin/bash
echo "boat $*" >>"$FAKE/calls"
case "$1 $2" in
  "env list") if [ -f "$FAKE/env" ]; then echo '{"environments":[{"name":"rex-sandbox"}]}'; else echo '{"environments":[]}'; fi ;;
  "env new") [ ! -f "$FAKE/no-env-new" ] || { echo '{"error":"not allowed"}'; exit 1; }; touch "$FAKE/env"; echo '{}' ;;
  "new "*)
    if [ -f "$FAKE/plan" ]; then
      echo '{"event":"error","error":"Start the $20/month Boat plan to create sandboxes. Billing: https://boat.dev/dashboard?tab=billing&x=1"}'
    elif [ ! -f "$FAKE/env" ]; then echo '{"event":"error","error":"No environment named \"rex-sandbox\". Run boat env list to see yours."}'
    else echo '{"event":"error","error":"no machine is free"}'; fi
    exit 1 ;;
  *) echo '{}' ;;
esac
EOS
cat >"$bin/onecli" <<'EOS'
#!/bin/bash
echo "onecli $*" >>"$FAKE/calls"
echo '{"id":"pretend"}'
EOS
cat >"$bin/rex" <<'EOS'
#!/bin/bash
echo "rex $*" >>"$FAKE/calls"
EOS
cat >"$bin/open" <<'EOS'
#!/bin/bash
echo "open $*" >>"$FAKE/calls"
EOS
cp "$bin/open" "$bin/xdg-open"
printf '#!/bin/sh\nexit 1\n' >"$bin/curl"
chmod +x "$bin"/*

cat >"$tmp/tab.py" <<'EOS'
# tab.py <keys> <command...>: runs the command in a terminal and types the keys, which are named and split by
# commas. A key is typed when the screen offers "Q: close". After a key that leaves that screen as it is (b, an
# arrow, F2) the next one follows at once. Ends with 1 when keys are left or the command is not over in 40 s.
import os, pty, select, sys, time, fcntl, struct, termios
NAMES = {"enter": "\r", "ctrl-c": "\x03", "down": "\x1b[B", "f2": "\x1bOQ"}
keys, seen, end = sys.argv[1].split(","), b"", time.time() + 40
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            data = os.read(fd, 65536)
        except OSError:
            data = b""
        if not data:
            os.waitpid(pid, 0)
            sys.exit(0 if not keys else 1)
        seen += data
    if keys and b"Q: close" in seen:
        time.sleep(0.3)
        key = keys.pop(0)
        os.write(fd, NAMES.get(key, key).encode())
        if key in ("enter", "q", "ctrl-c"):
            seen = b""
os.kill(pid, 9)
sys.exit(1)
EOS

fail() { echo "FAIL ($label): $1" >&2; cat "$FAKE/calls" >&2; exit 1; }
count() { grep -c -- "$1" "$FAKE/calls" || true; }
is() { [ "$(count "$1")" = "$2" ] || fail "expected $2 of '$1', got $(count "$1")"; }

# start <label> [files the pretend boat looks at...]
start() {
  label=$1
  shift
  FAKE=$tmp/$label
  mkdir -p "$FAKE/state"
  : >"$FAKE/calls"
  for f; do touch "$FAKE/$f"; done
}
# tab <door|plain> <keys> [NAME=value...]
tab() {
  loader=$1 keys=$2
  shift 2
  env -i HOME="$tmp/home" PATH="$bin:$PATH" TERM=xterm LANG=C.UTF-8 TMPDIR="$tmp" FAKE="$FAKE" REX_BLOCK=block:1 \
    REX_SANDBOX_HOME="$FAKE/state" REX_SANDBOX_LOADER="$loader" "$@" \
    python3 "$tmp/tab.py" "$keys" "$here/bin/rex-sandbox" new demo --size small --tab-of session:1 >/dev/null ||
    fail "the tab did not end as it should"
}

for loader in door plain; do
  # A note from another Boat account: the environment is made here, and the sandbox is asked for once more.
  start "stale-$loader"
  echo old >"$FAKE/state/boat-environment"
  tab "$loader" q
  is '^boat env new rex-sandbox' 1
  is '^boat new ' 2
  [ "$(cat "$FAKE/state/boat-environment")" != old ] || fail "the old note is still there"
  echo "ok ($label): the environment is made again, once"

  # A plan error: B opens billing, Enter tries again with the same options, Q closes the session. The down
  # arrow and F2 send a B and a Q after an ESC, and do neither.
  start "plan-$loader" plan env
  tab "$loader" down,f2,b,enter,q
  is '^boat new .*--type small --name rex-sandbox-demo' 2
  is '^open https://boat.dev/dashboard?tab=billing&x=1$' 1
  is 'set_block_label.*"Failed: demo"' 2
  is 'set_block_label.*"Starting demo"' 1
  is '^rex kill session:1$' 1
  is '^onecli sessions end pretend' 2
  echo "ok ($label): billing, try again, close"

  # Any other failure offers no billing page.
  start "other-$loader" env
  tab "$loader" b,q
  is '^open ' 0
  is '^boat new ' 1
  echo "ok ($label): no billing page, and nothing is tried again by itself"

  # Ctrl-C at the question closes the session, as Q does.
  start "ctrl-c-$loader" env
  tab "$loader" ctrl-c
  is '^boat new ' 1
  is '^rex kill session:1$' 1
  echo "ok ($label): Ctrl-C at the question closes the session"
done

start named
echo old >"$FAKE/state/boat-environment"
tab plain q REX_SANDBOX_BOAT_ENVIRONMENT=mine
is '^boat env new' 0
is '^boat new ' 1
echo "ok (named): an environment you named is never made for you"

start refused no-env-new
echo old >"$FAKE/state/boat-environment"
tab plain q
is '^boat env new' 1
is '^boat new ' 1
[ ! -f "$FAKE/state/boat-environment" ] || fail "a note was written for an environment that was not made"
echo "ok (refused): when Boat will not make it, it is not tried again"
