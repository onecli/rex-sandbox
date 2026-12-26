#!/bin/sh
# Runs the installer against pretend home folders in a temporary directory, and checks every line it adds
# and takes out again. Your own home, ssh config and Rex config are never touched: each run gets only a
# pretend HOME and the system PATH. Needs no Rex, no Boat and no OneCLI.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
REQUIRE='require("rex_sandbox").setup()'
INCLUDE='Include ~/.config/rex-sandbox/ssh.d/*.conf'

fail() {
  echo "FAIL ($case): $*" >&2
  exit 1
}

# start <case>: a new pretend home.
start() {
  case=$1
  home=$tmp/$1/home
  mkdir -p "$home" "$tmp/$1/before"
}

# installer <"" or VAR=value> [--uninstall]
installer() {
  extra=$1
  shift
  env -i HOME="$home" PATH=/usr/bin:/bin:/usr/sbin:/sbin ${extra:+"$extra"} sh "$here/install.sh" "$@"
}

# same_as_before <what> <the copy made before the install> <the file now>
same_as_before() {
  if [ -f "$2" ]; then
    cmp -s "$2" "$3" || fail "$1 is not byte for byte what it was before the install"
  else
    [ ! -s "$3" ] || fail "$1 did not exist before the install and is not empty after the uninstall"
  fi
}

# roundtrip <"" or VAR=value> <where Rex reads its config> <how many times our own line is expected: 1 or 0>
# Installs, installs again, uninstalls, and compares the two files with what they were.
roundtrip() {
  extra=$1 init=$2 want=$3 before=$tmp/$case/before
  [ ! -f "$home/.ssh/config" ] || cp "$home/.ssh/config" "$before/ssh_config"
  [ ! -f "$init" ] || cp "$init" "$before/init.lua"

  installer "$extra" >"$tmp/$case/install.out" 2>&1 || fail "the installer failed: $(tail -1 "$tmp/$case/install.out")"
  [ "$(head -1 "$home/.ssh/config")" = "$INCLUDE" ] || fail "the Include line is not the first line of the ssh config"
  [ "$(grep -c -x -F -e "$REQUIRE" "$init" || true)" = "$want" ] ||
    fail "init.lua should hold our line $want time(s), alone on its line"
  [ "$(grep -c rex_sandbox "$init" || true)" = 1 ] || fail "init.lua should load the plugin once"
  [ -f "$(dirname "$init")/rex_sandbox.lua" ] || fail "the plugin is not beside Rex's config file"
  [ -x "$home/.local/bin/rex-sandbox" ] || fail "the command is not linked"

  cp "$home/.ssh/config" "$tmp/$case/ssh_config.1"
  cp "$init" "$tmp/$case/init.lua.1"
  installer "$extra" >/dev/null 2>&1 || fail "the second install failed"
  cmp -s "$tmp/$case/ssh_config.1" "$home/.ssh/config" || fail "a second install changed the ssh config"
  cmp -s "$tmp/$case/init.lua.1" "$init" || fail "a second install changed init.lua"

  installer "$extra" --uninstall >"$tmp/$case/uninstall.out" 2>&1 || fail "the uninstall failed"
  same_as_before "the ssh config" "$before/ssh_config" "$home/.ssh/config"
  same_as_before "init.lua" "$before/init.lua" "$init"
  if [ -e "$home/.local/share/rex-sandbox" ] || [ -e "$home/.local/bin/rex-sandbox" ] ||
    [ -e "$(dirname "$init")/rex_sandbox.lua" ]; then
    fail "the uninstall left program files"
  fi
  echo "ok ($case)"
}

# An account with no ssh config and no Rex config.
start blank
roundtrip "" "$home/.config/rex/init.lua" 1

# The usual case: both files exist and end with a line end.
start usual
mkdir -p "$home/.ssh" "$home/.config/rex"
printf 'Host work\n  User me\n\nHost *\n  ServerAliveInterval 30\n' >"$home/.ssh/config"
printf 'rex.bind("cmd+k", "clear")\n' >"$home/.config/rex/init.lua"
roundtrip "" "$home/.config/rex/init.lua" 1

# Last lines with no line end, and an ssh config that opens with empty lines.
start no-line-end
mkdir -p "$home/.ssh" "$home/.config/rex"
printf '\n\nHost work\n  User me' >"$home/.ssh/config"
printf 'local x = 1\n-- my settings' >"$home/.config/rex/init.lua"
roundtrip "" "$home/.config/rex/init.lua" 1

# The line was changed to pass options, as the README shows: nothing is added, and uninstalling says that
# the line is still there.
start own-options
mkdir -p "$home/.config/rex"
printf 'require("rex_sandbox").setup{ vault = "work" }\n' >"$home/.config/rex/init.lua"
roundtrip "" "$home/.config/rex/init.lua" 0
grep -q 'line 1:' "$tmp/$case/uninstall.out" || fail "the uninstall did not say that init.lua still loads the plugin"

# A comment that names the plugin does not count as loading it.
start comment-only
mkdir -p "$home/.config/rex"
printf -- '-- require("rex_sandbox").setup()\n' >"$home/.config/rex/init.lua"
installer "" >/dev/null 2>&1 || fail "the installer failed"
[ "$(grep -c -x -F -e "$REQUIRE" "$home/.config/rex/init.lua" || true)" = 1 ] || fail "our line was not added under the comment"
echo "ok ($case)"

# Rex reads its config from XDG_CONFIG_HOME when that is set, and from REX_CONFIG before anything else.
start xdg
roundtrip "XDG_CONFIG_HOME=$home/cfg" "$home/cfg/rex/init.lua" 1
[ ! -e "$home/.config/rex" ] || fail "something was written to ~/.config/rex although XDG_CONFIG_HOME is set"

start rex-config
roundtrip "REX_CONFIG=$home/elsewhere/my.lua" "$home/elsewhere/my.lua" 1
[ ! -e "$home/.config/rex" ] || fail "something was written to ~/.config/rex although REX_CONFIG is set"
