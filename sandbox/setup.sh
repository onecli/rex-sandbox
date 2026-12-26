#!/bin/bash
# rex-sandbox setup. Runs inside a new sandbox, started by the first command rex-sandbox sends into it
# (see first_visit in bin/rex-sandbox), which also made the one-time key. It holds no secret.
#
# Everything on the way to a usable session runs side by side:
#   OneCLI           the current release, one direct download, checked against its published checksum
#   Rex              the current stable archive into ~/.local/bin, checked against its published checksum
#   the sandbox's id asked from Boat with the sandbox's own sign-in, which the idle watcher needs
#   the system       the idle watcher, and two network settings: sshd's socket sends small packets at once,
#                    and connections keep their speed after a quiet moment
#   custom.sh        your own setup, when you have one. The session does not wait for it.
#
# It ends by writing one of two files in ~/.config/rex-sandbox: setup-ok, or setup-failed with the reasons.
# (The first command removed both, so one left in a saved image never passes for this run's answer.)
# A sandbox made from a saved image may already have both tools. Then they are not downloaded again.
# (Boat gives a sandbox made from an image a sign-in of its own only when the image was saved from a sandbox
# that had one. An image saved from a `boat new --no-env` sandbox gives sandboxes with none. Seen live.)
exec >/tmp/rex-sandbox-setup.log 2>&1
now() { date +%s%3N; }
C=$HOME/.config/rex-sandbox
B=$HOME/.local/bin
mkdir -p "$C" "$B"
case "$(uname -m)" in
  x86_64 | amd64) ARCH=amd64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
  *) echo "this kind of machine is not supported: $(uname -m)" >"$C/setup-failed"; exit 1 ;;
esac
echo "start $(now)"

# Your own setup (optional). It starts first and runs beside everything else.
if [ -f "$C/custom.sh" ]; then
  (
    bash "$C/custom.sh" >/tmp/rex-sandbox-custom.log 2>&1
    rc=$?
    echo "custom $(now) exit $rc"
    echo "$rc" >"$C/custom-done"
  ) &
fi

TOOLS=""

# What your computer found out while this sandbox was being made: which OneCLI and which Rex are current
# ("current", written by bin/rex-sandbox). Without it the sandbox asks by itself, which takes longer.
known() { [ -f "$C/current" ] && awk -v k="$1" '$1 == k { $1 = ""; sub(/^ /, ""); print; exit }' "$C/current"; }

# Three things for the system, in one job, so that systemd reads its files once.
#
# The idle watcher. It arrived as a plain file with the first command. It is installed every time, so that a
# sandbox made from a saved image runs this version and not the image's.
#
# sshd's listening socket, set to send every small packet at once (TCP_NODELAY). Connections get the
# setting from the socket they come in on. sshd turns it on by itself only once a terminal or a command
# starts, so never for a tunnel, which is how Rex connects, and not during the sign-in. Left off, a key
# that is typed while the answer to the one before is still on its way comes back a round trip late, and
# the sign-in waits a round trip more at two of its steps. (The other half is the relay in bin/rex-sandbox.)
#
# And a connection that was quiet for a moment keeps its sending speed (tcp_slow_start_after_idle off).
# Linux otherwise starts slowly again after less than a second of silence, so the screen that is drawn
# after you stopped to read takes a round trip longer to arrive.
#
# The two settings are files. A small program, rex-sandbox-net, puts them into effect: the socket is opened
# again (connections that are open stay open) and the kernel reads its file. It does so once per start of
# the machine. Here that is before setup-ok, so the first connection from your computer already has both.
# It has to be done again after a long sleep: Boat then starts the sandbox on a machine that was running
# before it was given this disk, with sshd's socket already open and the kernel's settings already read
# (seen live: the socket's unit said NoDelay, and a typed key still came back late). So rex-sandbox runs
# the program each time it visits the sandbox (learn_host_key in bin/rex-sandbox). /run is empty after
# every start, and the file the program leaves there says "done for this start".
#
# The job's root work is done in one root shell. Each `sudo` costs about a hundredth of a second of a
# core, and in the setup's first half second the sandbox's cores are what everything waits for.
(
  sudo bash -s "$C" "$B" "$(id -un)" "$(id -u)" "$HOME" <<'ROOT'
C=$1 B=$2 user=$3 uid=$4 home=$5
printf 'net.ipv4.tcp_slow_start_after_idle = 0\n' >/etc/sysctl.d/90-rex-sandbox.conf
if systemctl is-active --quiet ssh.socket; then
  mkdir -p /etc/systemd/system/ssh.socket.d
  printf '[Socket]\nNoDelay=yes\n' >/etc/systemd/system/ssh.socket.d/10-rex-sandbox.conf
fi
cat >/usr/local/bin/rex-sandbox-net <<'NET'
#!/bin/sh
# Puts rex-sandbox's two network settings into effect, once per start of the machine. Run as root.
# What they are and why is told in rex-sandbox's setup script, sandbox/setup.sh.
[ -e /run/rex-sandbox-net ] && exit 0
systemctl daemon-reload
sysctl -q -p /etc/sysctl.d/90-rex-sandbox.conf
# sshd's socket is opened again, and systemd starts sshd again with it. Refused (systemd refuses a sixth
# start within ten seconds), the socket would stay closed and the sandbox would have no way in. So the
# refusal is then cleared, for the socket and for sshd, and the socket is started by name. Should that
# fail too, no done-file is left and this program runs again at the next visit.
if systemctl is-active --quiet ssh.socket; then
  systemctl restart ssh.socket || { systemctl reset-failed ssh.socket ssh.service; systemctl start ssh.socket; } || exit 1
fi
: >/run/rex-sandbox-net
NET
chmod 755 /usr/local/bin/rex-sandbox-net
if [ -f "$C/rex-sandbox-watch" ]; then
  install -m 755 "$C/rex-sandbox-watch" /usr/local/bin/rex-sandbox-watch
  cat >/etc/systemd/system/rex-sandbox-watch.service <<UNIT
[Unit]
Description=Stops this sandbox when its Rex session is idle
After=network-online.target
[Service]
User=$user
Environment=HOME=$home XDG_RUNTIME_DIR=/run/user/$uid PATH=$B:/usr/local/bin:/usr/bin:/bin
EnvironmentFile=-$C/watch.env
ExecStart=/usr/local/bin/rex-sandbox-watch
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
  systemctl --no-reload enable rex-sandbox-watch >/dev/null 2>&1
fi
# One reading of systemd's files, by rex-sandbox-net, brings in the watcher and the socket's setting.
rm -f /run/rex-sandbox-net
/usr/local/bin/rex-sandbox-net
systemctl restart rex-sandbox-watch >/dev/null 2>&1
ROOT
  echo "system $(now)"
) &
TOOLS="$TOOLS $!"

# OneCLI.
(
  if [ -x "$B/onecli" ] && [ -f "$C/onecli-ready" ]; then
    echo "onecli-was-there $(now)"
  else
    tag=$(known "onecli-$ARCH")
    [ -n "$tag" ] || tag=$(curl -fsSL "https://onecli.sh/cli/version?os=linux&arch=$ARCH" | head -1)
    f="onecli_${tag#v}_linux_${ARCH}.tar.gz"
    base="https://github.com/onecli/onecli-cli/releases/download/$tag"
    curl -fsSL -o "/tmp/$f" "$base/$f" &
    curl -fsSL -o /tmp/onecli-checksums.txt "$base/checksums.txt" &
    wait
    (cd /tmp && grep " $f\$" onecli-checksums.txt | sha256sum -c --status) &&
      tar -xzf "/tmp/$f" -C "$B" onecli && touch "$C/onecli-ready"
    echo "onecli $(now) $tag"
  fi
) &
TOOLS="$TOOLS $!"

# Rex.
(
  if [ -x "$B/rex" ] && [ -f "$C/rex-ready" ]; then
    echo "rex-was-there $(now)"
  else
    line=$(known "rex-linux-$ARCH.tar.gz")
    [ -n "$line" ] || line=$(curl -fsSL https://blob.superlogical.com/api/releases/rex/stable |
      jq -r --arg f "rex-linux-$ARCH.tar.gz" '.artifacts[] | select(.filename == $f) | "\(.downloadUrl) \(.sha256)"')
    curl -fsSL -o /tmp/rex.tgz "${line% *}" &&
      echo "${line#* }  /tmp/rex.tgz" | sha256sum -c --status &&
      tar -xzf /tmp/rex.tgz -C "$B" rex && ln -sf rex "$B/rex-open" &&
      "$B/rex" server install >/dev/null 2>&1 && touch "$C/rex-ready"
    echo "rex $(now)"
  fi
) &
TOOLS="$TOOLS $!"

# The sandbox's own id, asked with the sandbox's own Boat sign-in. Without that sign-in the watcher could
# never stop this sandbox, so the session is refused now instead of running up a bill later.
# boat is told not to look for an update of itself first. In a new sandbox that made this call take 1.2
# seconds where it takes 0.3, and it was then the last of the setup's jobs to end.
(
  for _ in 1 2 3 4; do
    id=$(BOAT_NO_UPDATE=1 boat list --json 2>/dev/null | jq -r '(.sandboxes // [])[0].id // empty')
    [ -n "$id" ] && break
    sleep 0.5
  done
  [ -n "$id" ] && echo "$id" >"$C/sandbox-id"
  echo "self $(now) ${id:-none}"
) &
TOOLS="$TOOLS $!"

# shellcheck disable=SC2086
wait $TOOLS
WHY=""
[ -f "$C/onecli-ready" ] || WHY="${WHY}OneCLI could not be downloaded or its checksum did not match. "
[ -f "$C/rex-ready" ] || WHY="${WHY}Rex could not be downloaded, its checksum did not match, or its server did not install. "
[ -s "$C/sandbox-id" ] || WHY="${WHY}the sandbox has no Boat sign-in of its own, so it could never stop itself when idle. If you start from an image, save that image from a sandbox made with: boat new --environment rex-sandbox. Otherwise turn the sign-in on for the Boat environment you use: boat env set <name> --boat-credentials true. "
if [ -z "$WHY" ]; then
  echo "tools $(now)"
  touch "$C/setup-ok"
else
  echo "tools-failed $(now)"
  # What curl said, when a download is what failed (a refusal by the server, for one).
  echo "$WHY$(grep '^curl: ' /tmp/rex-sandbox-setup.log | sort -u | head -3 | tr '\n' ' ')" >"$C/setup-failed"
fi
wait
