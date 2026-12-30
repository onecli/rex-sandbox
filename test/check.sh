#!/bin/sh
# Loads rex_sandbox.lua into a throwaway Rex config and checks that its four actions load without errors,
# with the right names and titles. Changes nothing in your own config and makes no sandbox.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
rex=${REX:-rex}
command -v "$rex" >/dev/null 2>&1 || rex="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$here/rex_sandbox.lua" "$tmp/rex_sandbox.lua"

# check <label> <setup options> <pattern every action name must match> <pattern every title must match> <bindings>
check() {
  cat >"$tmp/init.lua" <<EOF
local seen = {}
local real = rex.action
rex.action = function(def)
  assert(def.name:match("$3"), "bad name: " .. def.name)
  assert(def.title:match("$4"), "bad title: " .. def.title)
  -- The Rex app leaves an action with a required argument out of its palette. A "string" is required.
  for k, v in pairs(def.args or {}) do
    assert(type(v) ~= "string" or v:sub(-1) == "?", def.name .. " requires " .. k .. ": the app would not list it")
  end
  seen[#seen + 1] = def.name
  return real(def)
end
require("rex_sandbox").setup{ $2 }
rex.action = real
EOF
  out=$("$rex" config check "$tmp/init.lua") || { echo "$out"; echo "FAIL ($1): the config has errors" >&2; exit 1; }
  echo "$out" | grep -q '^actions: 4$' || { echo "$out"; echo "FAIL ($1): expected 4 actions" >&2; exit 1; }
  echo "$out" | grep -q "^bindings: $5\$" || { echo "$out"; echo "FAIL ($1): expected $5 bindings" >&2; exit 1; }
  echo "ok ($1): 4 actions, $5 bindings"
}

# On a Mac the plugin takes Cmd+V too.
mac=0
[ ! -x /usr/bin/osascript ] || mac=1
check default '' '^sandbox_[a-z]+$' '^Sandbox: ' $mac
check keys 'keys = { new = "cmd+shift+n", sessions = "cmd+shift+b", away = "cmd+shift+d" }' '^sandbox_[a-z]+$' '^Sandbox: ' $((3 + mac))
check "no paste" 'keys = { paste = false }' '^sandbox_[a-z]+$' '^Sandbox: ' 0
check label 'label = "Work Mac"' '^sandbox_work_mac_[a-z]+$' '^Sandbox %(Work Mac%): ' $mac
check options 'vault = "work", services = "github", size = "small", idle_minutes = 30' '^sandbox_[a-z]+$' '^Sandbox: ' $mac

# A Cmd+V of your own stays yours.
printf 'rex.bind("cmd+v", "pane.paste")\nrequire("rex_sandbox").setup()\nassert(#rex.bindings{ key = "cmd+v" } == 1 and rex.bindings{ key = "cmd+v" }[1].action == "pane.paste")\n' >"$tmp/init.lua"
out=$("$rex" config check "$tmp/init.lua" 2>&1) || { echo "$out"; echo "FAIL (your own Cmd+V): it was taken" >&2; exit 1; }
echo "ok (your own Cmd+V): it is left alone"

# The door that New Session's tab draws: it compiles, with warnings on.
perl -wc "$here/bin/rex-sandbox-door" 2>&1 | grep -q 'syntax OK' || { perl -wc "$here/bin/rex-sandbox-door"; echo "FAIL (door): perl -wc" >&2; exit 1; }
echo "ok (door): perl -wc"

# The helper that keeps a sandbox's terminals in it (rex do runs it): it compiles, in Rex's own Lua.
printf 'assert(loadfile("%s"))\n' "$here/bin/rex-sandbox-tabs.lua" >"$tmp/tabs.lua"
out=$("$rex" config check "$tmp/tabs.lua" 2>&1) || { echo "$out"; echo "FAIL (tabs): bin/rex-sandbox-tabs.lua does not compile" >&2; exit 1; }
echo "ok (tabs): bin/rex-sandbox-tabs.lua compiles"
