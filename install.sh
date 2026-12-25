#!/bin/sh
# Installs rex-sandbox for your account. No sudo.
#
#   sh install.sh               from a checkout
#   sh install.sh --uninstall   take it out again. Your sandbox sessions are left alone
#
# What it changes:
#   ~/.local/share/rex-sandbox/      the program files
#   ~/.local/bin/rex-sandbox         a link to the command
#   ~/.config/rex/rex_sandbox.lua    the Rex plugin
#   ~/.config/rex/init.lua           one line added: require("rex_sandbox").setup()
#   ~/.ssh/config                    one line added at the top: Include ~/.config/rex-sandbox/ssh.d/*.conf
# It is safe to run again: nothing is added twice.
set -eu

REPO_TARBALL=${REX_SANDBOX_TARBALL:-https://github.com/onecli/rex-sandbox/archive/refs/heads/main.tar.gz}
SHARE=${XDG_DATA_HOME:-$HOME/.local/share}/rex-sandbox
BIN=$HOME/.local/bin
REXDIR=$HOME/.config/rex
STATE=$HOME/.config/rex-sandbox
REQUIRE='require("rex_sandbox").setup()'
INCLUDE='Include ~/.config/rex-sandbox/ssh.d/*.conf'

say() { printf '%s\n' "$*"; }

if [ "${1:-}" = "--uninstall" ]; then
  rm -f "$BIN/rex-sandbox" "$REXDIR/rex_sandbox.lua"
  rm -rf "${SHARE:?}"
  for f in "$REXDIR/init.lua" "$HOME/.ssh/config"; do
    [ -f "$f" ] || continue
    grep -q -F -e "$REQUIRE" -e "$INCLUDE" "$f" || continue
    # The file without our line, and without the empty lines that line left at the top.
    grep -v -F -e "$REQUIRE" -e "$INCLUDE" "$f" | awk 'NF { seen = 1 } seen' >"$f.rex-sandbox.tmp" || true
    cat "$f.rex-sandbox.tmp" >"$f"
    rm -f "$f.rex-sandbox.tmp"
  done
  say "rex-sandbox is removed. Your sessions and settings are still in $STATE."
  say "Delete each sandbox first if you no longer want it: it keeps its disk at your provider."
  exit 0
fi

# Where the files come from: this checkout, or the repository's archive.
here=$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo "")
tmp=""
if [ -n "$here" ] && [ -f "$here/bin/rex-sandbox" ]; then
  src=$here
else
  command -v curl >/dev/null 2>&1 || { say "curl is needed to download rex-sandbox"; exit 1; }
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL "$REPO_TARBALL" | tar -xz -C "$tmp"
  src=$(find "$tmp" -maxdepth 2 -name rex_sandbox.lua -exec dirname {} \; | head -1)
  [ -n "$src" ] || { say "the download did not hold rex-sandbox"; exit 1; }
fi

mkdir -p "$SHARE" "$BIN" "$REXDIR" "$STATE/ssh.d"
rm -rf "${SHARE:?}/bin" "${SHARE:?}/providers" "${SHARE:?}/sandbox"
cp -R "$src/bin" "$src/providers" "$src/sandbox" "$SHARE/"
cp "$src/rex_sandbox.lua" "$SHARE/rex_sandbox.lua"
chmod +x "$SHARE/bin/rex-sandbox" "$SHARE/sandbox/setup.sh" "$SHARE/sandbox/rex-sandbox-watch"
ln -sf "$SHARE/bin/rex-sandbox" "$BIN/rex-sandbox"
cp "$src/rex_sandbox.lua" "$REXDIR/rex_sandbox.lua"

touch "$REXDIR/init.lua"
grep -q -F "$REQUIRE" "$REXDIR/init.lua" || printf '%s\n' "$REQUIRE" >>"$REXDIR/init.lua"

# The Include line goes first: ssh applies a line only from where it stands, and a line under a Host block
# would count for that host alone.
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
touch "$HOME/.ssh/config"
chmod 600 "$HOME/.ssh/config"
if ! grep -q -F "$INCLUDE" "$HOME/.ssh/config"; then
  { printf '%s\n\n' "$INCLUDE"; cat "$HOME/.ssh/config"; } >"$HOME/.ssh/config.rex-sandbox.tmp"
  cat "$HOME/.ssh/config.rex-sandbox.tmp" >"$HOME/.ssh/config"
  rm -f "$HOME/.ssh/config.rex-sandbox.tmp"
fi

if command -v rex >/dev/null 2>&1; then rex config reload >/dev/null 2>&1 || true; fi

say "rex-sandbox is installed."
case ":$PATH:" in *":$BIN:"*) ;; *) say "Add $BIN to your PATH to use the rex-sandbox command in a shell." ;; esac
say ""
"$BIN/rex-sandbox" doctor || say "
Fix what is marked above, then try: rex-sandbox new"
