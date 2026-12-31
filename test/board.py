#!/usr/bin/env python3
"""The board in a terminal of its own, for test/sidebar.sh: as wide as a Mac's window, then as a phone.

It stays open when no key is pressed, no line is wider than the window, a click on a sandbox's name asks Rex for its tab,
a click on a pull request opens that, and it ends with its terminal.
"""
import fcntl
import glob
import os
import pty
import re
import select
import struct
import sys
import termios
import time
import unicodedata

T, root = os.environ["T"], sys.argv[1]
CALLS = T + "/calls"
bad = []


def wide(text):
    n = 0
    for c in text:
        if c == "\ufe0f":
            continue
        n += 2 if unicodedata.east_asian_width(c) in "WF" or c == "\u26a0" else 1
    return n


def calls():
    try:
        return open(CALLS).read()
    except OSError:
        return ""


def board(cols, rows):
    name = "%d columns" % cols
    pid, fd = pty.fork()
    if pid == 0:
        time.sleep(0.3)  # until it has its size
        os.environ.update(REX_SANDBOX_HOME=T + "/state", REX_SANDBOX_REX=T + "/bin/rex", TERM="xterm")
        os.execv("/bin/bash", ["/bin/bash", root + "/bin/rex-sandbox", "stages", "--board"])
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    out = b""

    def watch(seconds):
        nonlocal out
        end = time.time() + seconds
        while time.time() < end:
            if select.select([fd], [], [], 0.2)[0]:
                try:
                    out += os.read(fd, 65536)
                except OSError:
                    return

    watch(4)
    # The table as it was drawn last, line by line, without what colors it.
    text = out.decode(errors="replace").split("\033[3J")[-1]
    text = re.sub(r"\033\]8;;[^\033]*\033\\", "", text)
    text = re.sub(r"\033\[[0-9;]*m", "", text)
    lines = [re.split(r"\033", l)[0].rstrip("\r") for l in text.split("\n")]
    for word in ("NEEDS YOU", "#5"):
        if not any(word in l for l in lines):
            bad.append("%s: no %s in %r" % (name, word, lines))
    for word in ("Updated", "to check now", "cmd + click a name or a PR"):
        if word not in out.decode(errors="replace"):
            bad.append("%s: the lines at the bottom do not say: %s" % (name, word))
    bad.extend("%s: %d wide: %r" % (name, wide(l), l) for l in lines if wide(l) > cols)

    def click(word, button=0):
        for y, l in enumerate(lines, 1):
            if word in l:
                x = wide(l[: l.index(word)]) + 1
                os.write(fd, b"\033[<%d;%d;%dM\033[<%d;%d;%dm" % (button, x, y, button, x, y))
                watch(3)
                return
        bad.append("%s: nothing to click: %s" % (name, word))

    click("web")
    if "go session.select session_id=sb window_id=wb" not in calls():
        bad.append("%s: a click on a name: %r" % (name, calls()))
    if os.path.exists(CALLS):
        os.remove(CALLS)
    click("web", 8)
    if "go session.select session_id=sb window_id=wb" not in calls():
        bad.append("%s: cmd and a click on a name: %r" % (name, calls()))
    click("#5", 8)
    if "open https" in calls():
        bad.append(name + ": with cmd held the app opens a link itself, and this did too")
    click("#5")
    if "open https://github.com/o/r/pull/5" not in calls():
        bad.append("%s: a click on a pull request: %r" % (name, calls()))
    # The button, and the key with a number, write the same note. (With the stages off, so that no round runs here.)
    for how in ("button", "key"):
        for f in glob.glob(T + "/state/stages/*/sent.json") + glob.glob(T + "/state/stages/*/on"):
            os.remove(f)
        if how == "button":
            click("Sent to review")
        else:
            os.write(fd, b"s")
            watch(0.5)
            os.write(fd, b"1")
            watch(3)
        note = "".join(open(f).read() for f in glob.glob(T + "/state/stages/*/sent.json"))
        if "https://github.com/o/r/pull/5" not in note:
            bad.append("%s: sent to review, by its %s: %r" % (name, how, note))
    if os.waitpid(pid, os.WNOHANG)[0]:
        bad.append(name + ": it closed by itself")
        return
    # The terminal goes first, as when Rex closes a tab: a program does not end before what it wrote is read. The board
    # has to notice that by itself.
    os.close(fd)
    left = time.time() + 8
    while time.time() < left:
        if os.waitpid(pid, os.WNOHANG)[0]:
            return
        time.sleep(0.1)
    os.kill(pid, 9)
    os.waitpid(pid, 0)
    bad.append(name + ": it went on after its terminal was gone")


for size in ((140, 40), (49, 50)):
    if os.path.exists(CALLS):
        os.remove(CALLS)
    board(*size)
if bad:
    print("\n".join(bad))
sys.exit(bool(bad))
