#!/bin/sh
# Installs rex-sandbox for your account. No sudo.
#
#   sh install.sh               from a checkout
#   sh install.sh --uninstall   take it out again. Your sandbox sessions are left alone
#
# What it changes:
#   ~/.local/share/rex-sandbox/      the program files
#   ~/.local/bin/rex-sandbox         a link to the command
#   ~/.config/rex/rex_sandbox.lua    the Rex plugin, beside Rex's config file
#   ~/.config/rex/init.lua           one line added: require("rex_sandbox").setup()
#                                    (Rex's config file is where Rex itself looks: REX_CONFIG, or rex/init.lua
#                                    under XDG_CONFIG_HOME, or the path above)
#   ~/.ssh/config                    one line added at the top: Include ~/.config/rex-sandbox/ssh.d/*.conf
# It is safe to run again: nothing is added twice, and a line of your own that loads the plugin is left as it is.
# Uninstalling takes out exactly the lines above and leaves every other byte of the two files as it was.
set -eu

REPO_TARBALL=${REX_SANDBOX_TARBALL:-https://github.com/onecli/rex-sandbox/archive/refs/heads/main.tar.gz}
SHARE=${XDG_DATA_HOME:-$HOME/.local/share}/rex-sandbox
BIN=$HOME/.local/bin
INIT=${REX_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/rex/init.lua}
REXDIR=$(dirname "$INIT")
STATE=$HOME/.config/rex-sandbox
REQUIRE='require("rex_sandbox").setup()'
INCLUDE='Include ~/.config/rex-sandbox/ssh.d/*.conf'

say() { printf '%s\n' "$*"; }

# Does Rex's config load the plugin already? A line of your own with options counts. A comment does not.
loads_plugin() { [ -f "$INIT" ] && grep -v '^[[:space:]]*--' "$INIT" | grep -q 'require.*rex_sandbox'; }

# Takes one line of ours out of a file and leaves every other byte as it was, the missing line end of a last
# line included.
#   take_out <file> <the line> <1 when the empty line under it is ours too>
take_out() {
  [ -f "$1" ] || return 0
  grep -q -x -F -e "$2" "$1" || return 0
  ends=1
  [ -z "$(tail -c 1 "$1")" ] || ends=0
  OURS=$2 awk -v under="$3" -v ends="$ends" '
    $0 == ENVIRON["OURS"] { gap = under; next }
    gap == 1 && $0 == "" { gap = 0; next }
    { gap = 0; printf "%s%s", sep, $0; sep = "\n"; any = 1 }
    END { if (any && ends == 1) printf "\n" }' "$1" >"$1.rex-sandbox.tmp"
  cat "$1.rex-sandbox.tmp" >"$1"
  rm -f "$1.rex-sandbox.tmp"
}

if [ "${1:-}" = "--uninstall" ]; then
  rm -f "$BIN/rex-sandbox" "$REXDIR/rex_sandbox.lua"
  rm -rf "${SHARE:?}"
  take_out "$INIT" "$REQUIRE" 0
  take_out "$HOME/.ssh/config" "$INCLUDE" 1
  say "rex-sandbox is removed. Your sessions and settings are still in $STATE."
  say "Delete each sandbox first if you no longer want it: it keeps its disk at your provider."
  if loads_plugin; then
    say ""
    say "$INIT still loads the plugin with a line of your own. Take it out, or Rex reports an error there:"
    grep -n 'require.*rex_sandbox' "$INIT" | sed 's/^/  line /'
  elif command -v rex >/dev/null 2>&1; then
    # Without this the running Rex server keeps offering the sandbox actions until it is restarted.
    rex config reload >/dev/null 2>&1 || true
  fi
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

# Our line goes on a line of its own. A last line with no line end would otherwise get it glued on, so the
# file keeps its own way of ending: with a line end, or without one.
touch "$INIT"
if ! loads_plugin; then
  if [ -z "$(tail -c 1 "$INIT")" ]; then printf '%s\n' "$REQUIRE" >>"$INIT"; else printf '\n%s' "$REQUIRE" >>"$INIT"; fi
fi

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

# The helper that watches the tabs outlives an update. The old one ends here, and the reload starts the new one.
pkill -u "$(id -u)" -f "$SHARE/bin/rex-sandbox-tabs.lua" >/dev/null 2>&1 || true
if command -v rex >/dev/null 2>&1; then rex config reload >/dev/null 2>&1 || true; fi

say "rex-sandbox is installed."
case ":$PATH:" in *":$BIN:"*) ;; *) say "Add $BIN to your PATH to use the rex-sandbox command in a shell." ;; esac
say ""
"$BIN/rex-sandbox" doctor || say "
Fix what is marked above, then try: rex-sandbox new"
