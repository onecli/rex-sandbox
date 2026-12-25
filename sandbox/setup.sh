#!/bin/bash
# rex-sandbox setup. Runs inside a new sandbox the moment it is ready. It holds no secret.
#
# Everything on the way to a usable session runs side by side:
#   a one-time key   so the vault token can arrive encrypted (the provider's API carries only ciphertext)
#   OneCLI           the current release, one direct download, checked against its published checksum
#   Rex              the current stable archive into ~/.local/bin, checked against its published checksum
#   custom.sh        your own setup, when you have one. The session does not wait for it.
# The idle watcher is not needed to start working, so it is installed last.
#
# A sandbox made from a saved image already has both tools. Then only the key is made.
exec >/tmp/rex-sandbox-setup.log 2>&1
now() { date +%s%3N; }
C=$HOME/.config/rex-sandbox
B=$HOME/.local/bin
mkdir -p "$C" "$B"
chmod 700 "$HOME/.ssh" 2>/dev/null
case "$(uname -m)" in
  x86_64 | amd64) ARCH=amd64 ;;
  aarch64 | arm64) ARCH=arm64 ;;
  *) echo "unsupported machine: $(uname -m)"; echo failed >"$C/setup-failed"; exit 1 ;;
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

# shellcheck disable=SC2086
wait $TOOLS
if [ -f "$C/rex-ready" ] && [ -f "$C/onecli-ready" ] && [ -s "$C/box.pub" ]; then
  echo "tools $(now)"
else
  echo "tools-failed $(now)"
  echo failed >"$C/setup-failed"
fi

# The idle watcher. It arrived as a plain file with the create call, or is already in the image.
if [ -f "$C/rex-sandbox-watch" ] && ! systemctl is-enabled rex-sandbox-watch >/dev/null 2>&1; then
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
  sudo systemctl enable --now rex-sandbox-watch >/dev/null 2>&1
fi
echo "watcher $(now)"
wait
