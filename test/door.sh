#!/bin/sh
# Runs the picture that New Session's tab draws (bin/rex-sandbox-door) in a terminal of its own, with a
# stand-in for the making. Checks both ways of drawing (sextants, and half blocks with
# REX_SANDBOX_LOADER=blocks), a wide tab, a phone's, and one too small for the picture, each for a session
# that is made and for one that fails: the characters it draws with, that nothing is drawn outside the
# tab, the closing words and how it ends. Needs perl and python3 (for the terminal). Makes no sandbox.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/work.sh" <<'WORK'
#!/bin/sh
d=$1
sleep 0.3; echo "  ✓ Boat makes the sandbox (bx_test0000) 0.3 s"
if [ "$2" = fail ]; then
  echo "rex-sandbox: sandbox bx_test0000 deleted"
  echo "the vault demo does not exist" >"$d/why"; echo failed >"$d/status"; exit 1
fi
sleep 0.3; echo "  ✓ Rex and OneCLI go in 0.6 s"
sleep 0.3; echo "  ✓ the vault connects 0.9 s"
sleep 0.3; echo "  ✓ your Rex reaches it 1.2 s"
echo "tab 3" >"$d/status"
WORK

cat >"$tmp/run.py" <<'PY'
import fcntl, os, pty, re, select, struct, sys, termios, time
door, work, tmp = sys.argv[1:4]
bad = 0
# The letters of the output, without its colors, cursor moves and spaces (a space that is already on the
# screen is not written again, so words arrive without the spaces between them).
def letters(b):
    return re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|\s", "", b.decode("utf-8", "replace"))
def run(mode, cols, rows, end):
    d = os.path.join(tmp, "%s-%d-%s" % (mode, cols, end)); os.mkdir(d)
    pid, fd = pty.fork()
    if pid == 0:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        os.environ["REX_SANDBOX_LOADER"] = mode
        os.execvp("perl", ["perl", door, "test", d, "sh", work, d, end])
    out, t0, sent = b"", time.time(), False
    while time.time() - t0 < 30:
        if select.select([fd], [], [], 0.1)[0]:
            try: b = os.read(fd, 1 << 20)
            except OSError: break
            if not b: break
            out += b
        if end == "fail" and not sent and "PressEnter" in letters(out[-20000:]):
            os.write(fd, b"\n"); sent = True
    else:
        os.kill(pid, 9)    # it did not end in 30 seconds
    code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
    return code, out.decode("utf-8", "replace")
def check(label, ok, why):
    global bad
    if not ok: bad += 1; print("FAIL (door %s): %s" % (label, why), file=sys.stderr)
for mode in ("door", "blocks"):
    for cols, rows in ((142, 47), (46, 44), (80, 24)):
        for end in ("ok", "fail"):
            label = "%s %dx%d %s" % (mode, cols, rows, end)
            before = bad
            code, s = run(mode, cols, rows, end)
            sext = sum(1 for c in s if 0x1FB00 <= ord(c) <= 0x1FB3B)
            half = s.count("\u2580") + s.count("\u2584")
            picture = (cols, rows) != (80, 24)
            check(label, code == (0 if end == "ok" else 1), "ended with %d" % code)
            check(label, ("testisready" if end == "ok" else "thevaultdemodoesnotexist") in letters(s.encode()), "the closing words are missing")
            check(label, (sext > 100) == (picture and mode == "door"), "%d sextant characters" % sext)
            check(label, (half > 100) == (picture and mode == "blocks"), "%d half blocks" % half)
            at = [(int(r), int(c)) for r, c in re.findall(r"\x1b\[(\d+);(\d+)H", s)]
            check(label, at and max(r for r, _ in at) <= rows and max(c for _, c in at) <= cols, "drawn outside the tab")
            check(label, s.count("\x1b[?2026h") == s.count("\x1b[?2026l") > 5, "frames are not whole")
            if bad == before: print("ok (door %s)" % label)
sys.exit(1 if bad else 0)
PY

python3 -u "$tmp/run.py" "$here/bin/rex-sandbox-door" "$tmp/work.sh" "$tmp"
