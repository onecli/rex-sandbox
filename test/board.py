#!/usr/bin/env python3
"""The board in a terminal of its own, for test/sidebar.sh: it stays open when no key is pressed, and shows its table.

A Mac's bash 3.2 answers the same to "no key yet" and "no terminal any more", and the board once closed itself for it.
"""
import os
import pty
import select
import sys
import time

T, root = os.environ["T"], sys.argv[1]
pid, fd = pty.fork()
if pid == 0:
    os.environ.update(REX_SANDBOX_HOME=T + "/state", REX_SANDBOX_REX=T + "/bin/rex", TERM="xterm")
    os.execv("/bin/bash", ["/bin/bash", root + "/bin/rex-sandbox", "stages", "--board"])
out, end = b"", time.time() + 5
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            out += os.read(fd, 65536)
        except OSError:
            break
closed = os.waitpid(pid, os.WNOHANG)[0]
# The terminal goes first, as when Rex closes a tab: a program does not end before what it wrote is read. The board has
# to notice that by itself.
os.close(fd)
left = time.time() + 5
while not closed and time.time() < left:
    if os.waitpid(pid, os.WNOHANG)[0]:
        break
    time.sleep(0.1)
else:
    if not closed:
        os.kill(pid, 9)
        os.waitpid(pid, 0)
        print("it went on after its terminal was gone")
        sys.exit(1)
text = out.decode(errors="replace")
bad = [w for w in ("NEEDS YOU", "open #5", "Updated") if w not in text] + (["it closed by itself"] if closed else [])
if bad:
    print("missing:", bad, repr(text[-600:]))
sys.exit(bool(bad))
