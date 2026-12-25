#!/bin/bash
# rex-sandbox setup. Runs inside a new sandbox the moment it is ready. It holds no secret.
#
# Everything on the way to a usable session runs side by side:
#   a one-time key   so the vault token can arrive encrypted (the provider's API carries only ciphertext)
#   OneCLI           the current release, one direct download, checked against its published checksum
#   Rex              the current stable archive into ~/.local/bin, checked against its published checksum
#   the sandbox's id asked from Boat with the sandbox's own sign-in, which the idle watcher needs
#   custom.sh        your own setup, when you have one. The session does not wait for it.
# The idle watcher is not needed to start working, so it is installed last.
#
# It ends by writing one of two files in ~/.config/rex-sandbox: setup-ok, or setup-failed with the reasons.
# A sandbox made from a saved image may already have both tools. Then they are not downloaded again.
# (Boat gives a sandbox made from an image a sign-in of its own only when the image was saved from a sandbox
# that had one. An image saved from a `boat new --no-env` sandbox gives sandboxes with none. Seen live.)
exec >/tmp/rex-sandbox-setup.log 2>&1
now() { date +%s%3N; }
C=$HOME/.config/rex-sandbox
B=$HOME/.local/bin
mkdir -p "$C" "$B"
# Nothing from an earlier run (a saved image) may pass for this run's answer.
rm -f "$C/setup-ok" "$C/setup-failed" "$C/sandbox-id" "$C/box.pem" "$C/box.pub"
chmod 700 "$HOME/.ssh" 2>/dev/null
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

# The one-time key. Only its public half ever leaves the sandbox.
(
  umask 077
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$C/box.pem" 2>/dev/null
  openssl pkey -in "$C/box.pem" -pubout -out "$C/box.pub.tmp" 2>/dev/null && mv "$C/box.pub.tmp" "$C/box.pub"
  echo "key $(now)"
) &
TOOLS="$TOOLS $!"

# OneCLI.
(
  if [ -x "$B/onecli" ] && [ -f "$C/onecli-ready" ]; then
    echo "onecli-was-there $(now)"
  else
    tag=$(curl -fsSL "https://onecli.sh/cli/version?os=linux&arch=$ARCH" | head -1)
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
    line=$(curl -fsSL https://blob.superlogical.com/api/releases/rex/stable |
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
[ -s "$C/box.pub" ] || WHY="${WHY}the one-time key could not be made. "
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

# The idle watcher. It arrived as a plain file with the create call. It is installed every time, so that a
# sandbox made from a saved image runs this version and not the image's.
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
  sudo systemctl daemon-reload
  sudo systemctl enable rex-sandbox-watch >/dev/null 2>&1
  sudo systemctl restart rex-sandbox-watch >/dev/null 2>&1
fi
echo "watcher $(now)"
wait
