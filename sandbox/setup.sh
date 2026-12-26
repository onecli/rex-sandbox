#!/bin/bash
# rex-sandbox setup. Runs inside a new sandbox, started by the first command rex-sandbox sends into it
# (see first_visit in bin/rex-sandbox), which also made the one-time key. It holds no secret.
#
# Everything on the way to a usable session runs side by side:
#   OneCLI           the current release, one direct download, checked against its published checksum
#   Rex              the current stable archive into ~/.local/bin, checked against its published checksum
#   the sandbox's id asked from Boat with the sandbox's own sign-in, which the idle watcher needs
#   the system       the idle watcher, sshd's socket set to send small packets at once, and connections
#                    that keep their speed after a quiet moment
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
# The socket is opened again for it. Connections that are open stay open. It is done before setup-ok, so
# the first connection from your computer already has it.
#
# And a connection that was quiet for a moment keeps its sending speed (tcp_slow_start_after_idle off).
# Linux otherwise starts slowly again after less than a second of silence, so the screen that is drawn
# after you stopped to read takes a round trip longer to arrive. The file makes it hold after a sleep.
(
  printf 'net.ipv4.tcp_slow_start_after_idle = 0\n' | sudo tee /etc/sysctl.d/90-rex-sandbox.conf >/dev/null &&
    sudo sysctl -q -p /etc/sysctl.d/90-rex-sandbox.conf
  if [ -f "$C/rex-sandbox-watch" ]; then
    sudo install -m 755 "$C/rex-sandbox-watch" /usr/local/bin/rex-sandbox-watch
    sudo tee /etc/systemd/system/rex-sandbox-watch.service >/dev/null <<UNIT
[Unit]
Description=Stops this sandbox when its Rex session is idle
After=network-online.target
[Service]
User=$(id -un)
Environment=HOME=$HOME XDG_RUNTIME_DIR=/run/user/$(id -u) PATH=$B:/usr/local/bin:/usr/bin:/bin
EnvironmentFile=-$C/watch.env
ExecStart=/usr/local/bin/rex-sandbox-watch
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
UNIT
  fi
  nodelay=""
  if systemctl is-active --quiet ssh.socket && [ "$(systemctl show ssh.socket -p NoDelay --value)" != yes ]; then
    sudo mkdir -p /etc/systemd/system/ssh.socket.d
    printf '[Socket]\nNoDelay=yes\n' | sudo tee /etc/systemd/system/ssh.socket.d/10-rex-sandbox.conf >/dev/null
    nodelay=1
  fi
  # One reading of systemd's files brings in the watcher and the socket's setting.
  sudo systemctl --no-reload enable rex-sandbox-watch >/dev/null 2>&1
  sudo systemctl daemon-reload
  [ -n "$nodelay" ] && sudo systemctl restart ssh.socket
  sudo systemctl restart rex-sandbox-watch >/dev/null 2>&1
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
(
  for _ in 1 2 3 4; do
    id=$(boat list --json 2>/dev/null | jq -r '(.sandboxes // [])[0].id // empty')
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
  echo "$WHY" >"$C/setup-failed"
fi
wait
