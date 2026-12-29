#!/bin/sh
# What New Session's tab does when a sandbox is not made, with pretend boat, onecli, rex, curl and browser
# commands in a pretend home folder. Checks that rex-sandbox's Boat environment is made again when Boat does
# not know it (once, and never one you named), and that a failed tab says so and tries again, opens billing or
# closes, with the door and with plain steps: for its own keys only, never for a part of an arrow or a
# function key, and by itself a while after the last key. A try that works after one that failed leaves the
# session open, with the sandbox's tab in it. Python gives the tab its terminal.
# Makes no sandbox, reaches nothing outside and changes nothing in your own config.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bin=$tmp/home/.local/bin
mkdir -p "$bin"

# What the pretend sandbox answers to a command, as a real one does to its first: its SSH host key, the socket
# of its Rex server and the public half of a one-time key. The keys are made here and go with this folder.
ssh-keygen -q -t ed25519 -N "" -C pretend -f "$tmp/host"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$tmp/box.pem" 2>/dev/null
{
  cut -d' ' -f1,2 "$tmp/host.pub"
  echo /run/user/1000/rex/server.sock
  openssl pkey -in "$tmp/box.pem" -pubout
} >"$tmp/answer"

# The pretend boat makes no sandbox, for the reason the files of the case name. With "works" it makes one,
# sb1: at once, or after one refusal when "once" is there too.
cat >"$bin/boat" <<'EOS'
#!/bin/bash
if [ "$1" = exec ]; then echo "boat exec $2" >>"$FAKE/calls"; echo "$*" >>"$FAKE/exec"; else echo "boat $*" >>"$FAKE/calls"; fi
case "$1 $2" in
  "env list") if [ -f "$FAKE/env" ]; then echo '{"environments":[{"name":"rex-sandbox"}]}'; else echo '{"environments":[]}'; fi ;;
  "env new") [ ! -f "$FAKE/no-env-new" ] || { echo '{"error":"not allowed"}'; exit 1; }; touch "$FAKE/env"; echo '{}' ;;
  "new "*)
    if [ -f "$FAKE/plan" ]; then
      echo '{"event":"error","error":"Start the $20/month Boat plan to create sandboxes. Billing: https://boat.dev/dashboard?tab=billing&x=1"}'
    elif [ ! -f "$FAKE/env" ]; then echo '{"event":"error","error":"No environment named \"rex-sandbox\". Run boat env list to see yours."}'
    elif [ -f "$FAKE/works" ] && [ ! -f "$FAKE/once" ]; then
      printf '%s\n' '{"event":"created","id":"sb1"}' '{"event":"ready","id":"sb1"}'
      exit 0
    else
      rm -f "$FAKE/once"
      echo '{"event":"error","error":"no machine is free"}'
    fi
    exit 1 ;;
  "exec sb1") jq -n --arg out "$(cat "${FAKE%/*}/answer")" '{stdout: $out, exitCode: 0}' ;;
  "info sb1") echo '{"sandbox":{"state":"running","sshEndpoint":"203.0.113.7:2222"}}' ;;
  *) echo '{}' ;;
esac
EOS
cat >"$bin/onecli" <<'EOS'
#!/bin/bash
echo "onecli $*" >>"$FAKE/calls"
echo '{"id":"pretend","token":"pretend"}'
EOS
# The pretend rex is a Rex 1.1 server: it can hold a tab that runs on another host, and opens one when asked.
cat >"$bin/rex" <<'EOS'
#!/bin/bash
echo "rex $*" >>"$FAKE/calls"
case "$*" in
  "window new --help") echo "--host <id>" ;;
  "api describe session.new_block") echo '{"host":"string"}' ;;
  "api call hosts.list") echo '{"hosts":[{"id":"host:1","label":"demo"}]}' ;;
  "api call session.new_window "*) echo '{"window_id":"window:2"}' ;;
esac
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
# arrow, F2) the next one follows at once. "wait:2" types nothing for 2 seconds. A key named in pieces is
# typed piece by piece, a fifth of a second apart, the way a slow line brings it. The screen is read all the
# while, so the command is never held up by what it draws. How long the command went on after the last key
# goes to $FAKE/after, in seconds. Ends with 1 when keys are left or the command is not over in 40 s.
import os, pty, re, select, signal, sys, time, fcntl, struct, termios
NAMES = {"enter": ["\r"], "ctrl-c": ["\x03"], "down": ["\x1b[B"], "f2": ["\x1bOQ"], "alt-down": ["\x1b\x1b[B"],
         "down-in-two": ["\x1b[", "B"], "f2-in-two": ["\x1bO", "Q"]}
keys, seen, end, last = [k for k in sys.argv[1].split(",") if k], b"", time.time() + 40, time.time()
pid, fd = pty.fork()
if pid == 0:
    # A test started with & ignores Ctrl-C, and so would the command.
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    os.execvp(sys.argv[2], sys.argv[2:])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))


def screen(data):
    """What was drawn, with no colors, no cursor moves and no spaces: the door jumps over a cell that is empty."""
    return re.sub(rb"\x1b\[[0-9;?]*[A-Za-z]|\x1b\][^\x07]*\x07|\s", b"", data)


def read_for(seconds):
    """Reads the screen for that long. False when the command is over."""
    global seen
    until = time.time() + seconds
    while time.time() < until:
        if select.select([fd], [], [], max(until - time.time(), 0))[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                data = b""
            if not data:
                return False
            seen += data
    return True


def type_key(key):
    """Types one key, piece by piece. False when the command is over."""
    for n, piece in enumerate(NAMES.get(key, [key])):
        if n and not read_for(0.2):
            return False
        try:
            os.write(fd, piece.encode())
        except OSError:
            return False
    return True


going, drawn = True, b""
while going and time.time() < end:
    going = read_for(0.2)
    if going and keys and b"Q:close" in screen(seen):
        key = keys.pop(0)
        if key.startswith("wait:"):
            going = read_for(float(key[5:]))
            continue
        going = read_for(0.3) and type_key(key)
        last = time.time()
        if key in ("enter", "q", "ctrl-c"):
            drawn += seen
            seen = b""
if going:
    os.kill(pid, 9)
    sys.exit(1)
os.waitpid(pid, 0)
with open(os.path.join(os.environ["FAKE"], "screen"), "wb") as f:
    f.write(screen(drawn + seen))
with open(os.path.join(os.environ["FAKE"], "after"), "w") as f:
    f.write("%d\n" % (time.time() - last))
sys.exit(0 if not keys else 1)
EOS

fail() { echo "FAIL ($label): $1" >&2; cat "$FAKE/calls" >&2; exit 1; }
count() { grep -c -- "$1" "$FAKE/calls" || true; }
is() { [ "$(count "$1")" = "$2" ] || fail "expected $2 of '$1', got $(count "$1")"; }
# The sandbox's tab is open in the session and in front, and nothing that was made is taken away again.
kept() {
  is '^rex kill ' 0
  is '^boat delete ' 0
  is 'session.new_window .*"host":"host:1"' 1
  is 'session.focus_window .*"window_id":"window:2"' 1
  [ -f "$FAKE/state/sessions/demo.json" ] || fail "the session was not written down"
}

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
  set -- "$@" python3 "$tmp/tab.py" "$keys" "$here/bin/rex-sandbox" new demo --size small --tab-of session:1
  [ -z "${project:-}" ] || set -- "$@" --repo acme/web --agent claude --task "$task"
  env -i HOME="$tmp/home" PATH="$bin:$PATH" TERM=xterm LANG=C.UTF-8 TMPDIR="$tmp" FAKE="$FAKE" REX_BLOCK=block:1 \
    REX_SANDBOX_HOME="$FAKE/state" REX_SANDBOX_LOADER="$loader" "$@" >/dev/null ||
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

  # When Boat then makes the sandbox, the session goes on to its terminal with no key from you.
  start "found-$loader" works
  echo old >"$FAKE/state/boat-environment"
  tab "$loader" ""
  is '^boat env new rex-sandbox' 1
  is '^boat new ' 2
  # The door breaks a long line where it likes, the plain steps do not.
  [ "$loader" = door ] || grep -q 'madetheenvironmentrex-sandboxintheBoataccount' "$FAKE/screen" || fail "it does not say that the environment was made"
  is 'set_block_label.*"Failed: demo"' 0
  is '^onecli sessions end ' 0
  kept
  echo "ok ($label): with the environment made again, the sandbox is made"

  # A plan error: B opens billing, Enter tries again with the same options, Q closes the session. An arrow or a
  # function key sends a B or a Q after an ESC and does neither: not with Alt held (one more ESC), and not
  # when a slow line brings it in two pieces.
  start "plan-$loader" plan env
  tab "$loader" down,f2,alt-down,down-in-two,f2-in-two,b,enter,q
  is '^boat new .*--type small --name rex-sandbox-demo' 2
  is '^open https://boat.dev/dashboard?tab=billing&x=1$' 1
  is 'set_block_label.*"Failed: demo"' 2
  is 'set_block_label.*"Starting demo"' 1
  is '^rex kill session:1$' 1
  is '^onecli sessions end pretend' 2
  echo "ok ($label): billing, try again, close"

  # A try that works after one that failed: the sandbox's tab opens in the same session, which stays.
  start "again-$loader" env works once
  tab "$loader" enter
  is '^boat new ' 2
  is 'set_block_label.*"Failed: demo"' 1
  is 'set_block_label.*"Starting demo"' 1
  is '^onecli sessions end pretend' 1
  kept
  echo "ok ($label): Enter tries again, and when that works the session stays"

  # With a repository, an agent and a task: the second try carries all three into the sandbox.
  start "project-$loader" env works once
  task='say "hi"; $x'
  project=1
  tab "$loader" enter
  project=""
  kept
  sent=""
  for pack in $(grep -oE '<<<[A-Za-z0-9+/=]+' "$FAKE/exec" | cut -c4-); do
    sent=$sent$(printf '%s' "$pack" | openssl base64 -d -A | tar -xzOf - .config/rex-sandbox/project.json 2>/dev/null || true)
  done
  [ "$(printf '%s' "$sent" | jq -r '"\(.repo) \(.agent) \(.task)"')" = "acme/web claude $task" ] || fail "the second try sent '$sent'"
  echo "ok ($label): the repository, the agent and the task are there when it is tried again"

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

  # Left alone, the tab closes its session and tries nothing again. Any key starts the wait again, an arrow
  # too. The wait is ten minutes, and 7 seconds here: the arrow comes 2 seconds in, the end 7 seconds after it.
  start "alone-$loader" env
  tab "$loader" wait:2,down REX_SANDBOX_TAB_WAIT=7
  is '^boat new ' 1
  is '^rex kill session:1$' 1
  [ "$(cat "$FAKE/after")" -ge 6 ] || fail "the session closed $(cat "$FAKE/after") s after a key, not 7"
  echo "ok ($label): left alone it closes, a full wait after the last key"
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
