#!/bin/sh
# The mark before the name of a sandbox's Rex session (ICON): which mark a session gets, and that a session
# is still found by its sandbox's name, by bin/rex-sandbox (jq) and by the tabs helper (Lua), whichever mark
# it carries. Makes no sandbox, reaches nothing outside and changes nothing in your own config.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
rex=${REX:-rex}
command -v "$rex" >/dev/null 2>&1 || rex="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL ($1): $2" >&2
  exit 1
}

# in_script <state folder> <"unset" or the value of REX_SANDBOX_ICON> <bash code>: run the code with
# bin/rex-sandbox loaded, as test/pack.sh does.
in_script() {
  mkdir -p "$1"
  if [ "$2" = unset ]; then
    env -u REX_SANDBOX_ICON HERE="$here" REX_SANDBOX_HOME="$1" bash -c '. "$HERE/bin/rex-sandbox" || exit 1; '"$3"
  else
    HERE="$here" REX_SANDBOX_HOME="$1" REX_SANDBOX_ICON="$2" bash -c '. "$HERE/bin/rex-sandbox" || exit 1; '"$3"
  fi
}

# label <case> <state folder> <icon setting> <the label expected for the sandbox api-fix>
label() {
  got=$(in_script "$2" "$3" 'rex_label api-fix')
  [ "$got" = "$4" ] || fail "$1" "the session of api-fix is labelled '$got', not '$4'"
  echo "ok ($1): $4"
}

# plain <case> <state folder> <icon setting> <a session's label> <the name expected>
plain() {
  got=$(LABEL=$4 in_script "$2" "$3" 'jq -rn "$JQ_PLAIN"'"'"' $ENV.LABEL | plain'"'"'')
  [ "$got" = "$5" ] || fail "$1" "'$4' is read as '$got', not '$5'"
  echo "ok ($1): '$4' is '$5'"
}

label "the provider's mark" "$tmp/a" unset '⛵ api-fix'
label "no mark" "$tmp/a" '' 'api-fix'
label "a mark of your own" "$tmp/a" '[boat]' '[boat] api-fix'
mkdir -p "$tmp/b"
echo 'ICON=★' >"$tmp/b/config"
label "a mark in the config file" "$tmp/b" unset '★ api-fix'
label "an empty variable over the config file" "$tmp/b" '' 'api-fix'
mkdir -p "$tmp/c"
echo 'ICON=' >"$tmp/c/config"
label "no mark in the config file" "$tmp/c" unset 'api-fix'

plain "found: the provider's mark" "$tmp/a" unset '⛵ api-fix' api-fix
plain "found: no mark" "$tmp/a" unset 'api-fix' api-fix
plain "found: made before the mark was turned off" "$tmp/a" '' '⛵ api-fix' api-fix
plain "found: a mark of plain letters" "$tmp/a" '[boat]' '[boat] api-fix' api-fix
plain "found: made before the mark was changed" "$tmp/a" '[boat]' '⛵ api-fix' api-fix
plain "found: a mark with a space in it" "$tmp/a" 'on boat' 'on boat api-fix' api-fix
plain "found: asleep" "$tmp/a" unset '⛵ api-fix 💤' api-fix
plain "found: asleep, no mark" "$tmp/a" '' 'api-fix 💤' api-fix
plain "left alone: plain letters that are not the mark" "$tmp/a" unset '[boat] api-fix' '[boat] api-fix'
plain "left alone: a session you renamed" "$tmp/a" unset 'old api-fix' 'old api-fix'

# The tabs helper reads a label with a function of its own, in Rex's Lua. It is taken out of the file and
# run with a mark, as rex do gives it one (icon=).
cat >"$tmp/plain.lua" <<EOF
local f = assert(io.open("$here/bin/rex-sandbox-tabs.lua"))
local src = f:read("*a")
f:close()
local fn = assert(src:match("(local ASLEEP = .-local function plain%(label%).-\nend)\n"), "no plain() in the tabs helper")
local function with(icon) return assert((loadstring or load)("local ICON = ...\n" .. fn .. "\nreturn plain"))(icon) end
local function is(icon, label, want)
  local got = with(icon)(label)
  assert(got == want, ("with the mark '%s', '%s' is read as '%s', not '%s'"):format(icon, label, got, want))
end
is("⛵", "⛵ api-fix", "api-fix")
is("⛵", "api-fix", "api-fix")
is("", "⛵ api-fix", "api-fix")
is("[boat]", "[boat] api-fix", "api-fix")
is("[boat]", "⛵ api-fix", "api-fix")
is("on boat", "on boat api-fix", "api-fix")
is("⛵", "[boat] api-fix", "[boat] api-fix")
is("⛵", "old api-fix", "old api-fix")
is("⛵", nil, "")
is("⛵", "⛵ api-fix 💤", "api-fix")
is("", "api-fix 💤", "api-fix")
EOF
out=$("$rex" config check "$tmp/plain.lua" 2>&1) || { echo "$out"; fail "tabs helper" "it reads a session's label wrongly"; }
echo "ok (tabs helper): it reads a session's label the same way"
