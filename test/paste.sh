#!/bin/sh
# Cmd+V in a sandbox's terminal: what goes to the sandbox, what is pasted, and when it is left to Rex. With a
# pretend clipboard, a pretend sandbox (a folder here) and, for the plugin, a pretend Rex. Needs no sandbox.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL ($1): $2" >&2; exit 1; }
is() { [ "$2" = "$3" ] || fail "$1" "got: $2
expected: $3"; echo "ok ($1)"; }

mkdir -p "$tmp/state/sessions" "$tmp/sandbox" "$tmp/files/other"
echo '{"name":"api-fix","id":"bx_1"}' >"$tmp/state/sessions/api-fix.json"
echo picture >"$tmp/files/shot.png"
echo one >"$tmp/files/My shot (1).png"
echo two >"$tmp/files/other/shot.png"

# paste <what is on the clipboard, a path per line>: the helper's answer.
paste() {
  CLIP=$1 HERE="$here" T="$tmp" REX_SANDBOX_HOME="$tmp/state" bash -c '
    . "$HERE/bin/rex-sandbox"
    clipboard_files() { printf "%s" "$CLIP"; }
    client_is_here() { [ "$1" = here ]; }
    ssh() { for last; do :; done; [ -z "${DOWN:-}" ] || { echo "rex-sandbox: api-fix is asleep" >&2; cat >/dev/null; return 1; }; HOME=$T/sandbox sh -c "$last"; }
    cmd_paste api-fix "${CLIENT:-here}"'
}
there() { printf '%s' "$1" | jq -r '.paste // empty'; }

r=$(paste "$tmp/files/shot.png")
is "a picture is in the sandbox under the path that is pasted" "$(cat "$(there "$r")")" picture
case "$(there "$r")" in "$tmp/sandbox/.cache/rex-sandbox/pasted/"*/shot.png) ;; *) fail "the path" "$r" ;; esac
is "only you can read it" "$(ls -l "$(there "$r")" | cut -c1-10)" "-rw-------"

r=$(paste "$tmp/files/My shot (1).png
$tmp/files/shot.png
$tmp/files/other/shot.png")
# shellcheck disable=SC2046 # three paths, and none of them has a space
is "several files, each under a name that needs no quotes" "$(cat $(there "$r") | sort | tr '\n' ' ')" "one picture two "

is "nothing of the kind on the clipboard: Rex pastes" "$(paste '')" '{}'

mkdir "$tmp/files/third"
echo three >"$tmp/files/1-shot.png"
echo four >"$tmp/files/third/shot.png"
r=$(paste "$tmp/files/shot.png
$tmp/files/1-shot.png
$tmp/files/other/shot.png
$tmp/files/third/shot.png")
# shellcheck disable=SC2046 # four paths, and none of them has a space
is "none is lost when a number is taken too" "$(cat $(there "$r") | sort | tr '\n' ' ')" "four picture three two "

long=$(printf '%0200d' 7).png
echo long >"$tmp/files/$long"
r=$(paste "$tmp/files/$long")
case "$(there "$r")" in *7.png) ;; *) fail "a long name" "$r" ;; esac
is "a file with a very long name arrives, under its end" "$(cat "$(there "$r")")" long

# 60 MB of nothing, which take no room on the disk here and would be sent in full.
dd if=/dev/zero of="$tmp/files/hollow.png" bs=1 count=0 seek=62914560 2>/dev/null
is "the limit counts what would be sent" "$(paste "$tmp/files/hollow.png" | jq -r .failed)" "that is more than 50 MB. Copy it with: rex cp"
is "another device's Cmd+V does not get this computer's clipboard" "$(CLIENT=phone paste "$tmp/files/shot.png")" '{}'
is "a folder is refused, with what to do" "$(paste "$tmp/files/other" | jq -r .failed)" "other is not a file. A folder is copied with: rex cp -r"
is "a sandbox that is not reached is said" "$(DOWN=1 paste "$tmp/files/shot.png" | jq -r .failed)" "it could not be sent to api-fix. api-fix is asleep"

# What was pasted more than a week ago goes with the next paste.
old=$tmp/sandbox/.cache/rex-sandbox/pasted/old
mkdir "$old" && touch -t 202001010000 "$old"
r=$(paste "$tmp/files/shot.png")
[ ! -e "$old" ] && [ -f "$(there "$r")" ] || fail "old ones" "$(ls "$tmp/sandbox/.cache/rex-sandbox/pasted")"
echo "ok (what is older than a week goes)"

# ---- the clipboard itself, on a Mac. One of its own name, so yours is not touched.

board() {
  osascript -l JavaScript - "rex-sandbox-test-$$" "$@" 2>/dev/null <<'JS'
ObjC.import('AppKit')
function run(argv) {
  const board = $.NSPasteboard.pasteboardWithName(argv[0])
  board.clearContents
  if (argv[1] === 'files') {
    board.writeObjects($(argv.slice(2).map((path) => $.NSURL.fileURLWithPath(path))))
    return 'filled'
  }
  const square = $.NSImage.alloc.initWithSize($.NSMakeSize(4, 4))
  square.lockFocus
  $.NSColor.redColor.set
  $.NSRectFill($.NSMakeRect(0, 0, 4, 4))
  square.unlockFocus
  if (argv[1] !== 'text') board.setDataForType(square.TIFFRepresentation, 'public.tiff')
  if (argv[1] !== 'picture') board.setStringForType('hello', 'public.utf8-plain-text')
  return 'filled'
}
JS
}
clip() { HERE="$here" T="$tmp" REX_SANDBOX_HOME="$tmp/state" REX_SANDBOX_PASTEBOARD="rex-sandbox-test-$$" bash -c '. "$HERE/bin/rex-sandbox"; clipboard_files "$T/clip.png"'; }
if [ -x /usr/bin/osascript ] && [ "$(board picture)" = filled ]; then
  is "a picture on the clipboard is written as PNG" "$(clip) $(head -c 4 "$tmp/clip.png" | tail -c 3)" "$tmp/clip.png PNG"
  board text >/dev/null
  is "text is left to Rex" "$(clip)" ''
  board both >/dev/null
  is "text wins over a picture" "$(clip)" ''
  board files "$tmp/files/shot.png" "$tmp/files/My shot (1).png" >/dev/null
  is "files are given by their paths" "$(clip | sed 's|.*/||' | tr '\n' ',')" "shot.png,My shot (1).png,"
  # Its second line is the path of a file that was not picked.
  odd="$tmp/files/odd
$tmp/files"
  mkdir -p "$odd" && echo odd >"$odd/shot.png"
  board files "$odd/shot.png" >/dev/null
  is "a name with a line break sends nothing, least of all another file" "$(clip)" ''
else
  echo "skipped: the clipboard itself (needs a Mac with a screen)"
fi

# ---- the plugin's action, in Rex's own Lua, with Rex's calls pretended

rex=${REX:-rex}
command -v "$rex" >/dev/null 2>&1 || rex="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
cp "$here/rex_sandbox.lua" "$tmp/rex_sandbox.lua"
touch "$tmp/rex-sandbox"
cat >"$tmp/init.lua" <<EOF
package.path = "$tmp/?.lua;" .. package.path
local getenv = os.getenv
os.getenv = function(k) if k == "REX_SANDBOX_HOME" then return "$tmp/state" end return getenv(k) end
local actions, real = {}, { action = rex.action, exec = rex.exec, call = rex.call, session = rex.session, client = rex.client }
local did, answer
rex.action = function(def) actions[def.name] = def end
rex.exec = setmetatable({}, { __call = function(_, argv)
  did[#did + 1] = "asked " .. table.concat(argv, " ", 2)
  if not answer then return nil, "no such command" end
  return { ok = true, stdout = answer, stderr = "" }
end })
rex.call = function(method, args)
  if method == "block.event" then did[#did + 1] = args.event.type .. " " .. args.event.payload.text .. " into " .. args.block_id return {} end
  return { hosts = { { id = "h1", label = "api-fix" }, { id = "h2", label = "studio" } } }
end
rex.session = { list_blocks = function()
  local t = "com.superlogical.terminal"
  return { blocks = { { block_id = "in", host = "h1", creator_name = t }, { block_id = "mac", creator_name = t }, { block_id = "studio", host = "h2", creator_name = t } } }
end }
rex.client = { queue = function(name) did[#did + 1] = name end }
require("rex_sandbox").setup{ cli = "$tmp/rex-sandbox", keys = { paste = false } }
local function check(what, block, say, expected)
  did, answer = {}, say
  local ok, err = pcall(actions.sandbox_paste.run, { session_id = "s1", block_id = block, client_id = "c1", origin = "key" }, {})
  local got = table.concat(did, ", ") .. (ok and "" or ", error: " .. tostring(err))
  assert(got == expected, what .. ": " .. got)
end
local asked = "asked paste api-fix c1, "
check("a picture", "in", '{"paste":"/p/shot.png"}', asked .. "paste /p/shot.png into in")
check("text", "in", "{}", asked .. "pane.paste")
check("not sent", "in", '{"failed":"too big"}', asked:sub(1, -3) .. ", error: rex-sandbox: too big")
check("a broken helper", "in", nil, asked .. "pane.paste")
check("a terminal on this computer", "mac", '{"paste":"no"}', "pane.paste")
check("another host that is no sandbox", "studio", '{"paste":"no"}', "pane.paste")
for k, v in pairs(real) do rex[k] = v end
EOF
out=$("$rex" config check "$tmp/init.lua" 2>&1) || fail "the plugin" "$out"
echo "ok (the plugin: a sandbox's picture is pasted as its path, and all else is Rex's own paste)"
