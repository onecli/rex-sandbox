#!/bin/sh
# A sandbox that falls asleep: the tab that says so and wakes it (bin/rex-sandbox-tabs.lua, rex-sandbox asleep),
# and the agent whose conversation is opened again on another machine (sandbox/project.sh --resume). Rex's server,
# the sandbox and the agents are pretend ones. Makes no sandbox, reaches nothing outside and changes nothing in
# your own config.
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

# ---- when the tab opens and closes

# tabs <case> <Lua that plays the events and checks what was asked of Rex>. The helper runs with a pretend
# Rex: session s1 is api-fix's, with one terminal t1 on its host, in the tab w1. "provider" is what rex-sandbox state answers.
tabs() {
  cat >"$tmp/init.lua" <<EOF
local on, every, opened, closed, focused, zoomed, asked, active = {}, nil, {}, {}, nil, nil, 0, "w1"
local provider = "asleep"
local t1 = { block_id = "t1", label = "shell", host = "h1", window_id = "w1" }
local blocks = { t1 }
local label = "⛵ api-fix"
local fake = {
  args = { state = "$tmp", self = "rex-sandbox", icon = "⛵", env = "{}" }, json = rex.json,
  log = function() end, sleep = function() end, stop = function() end,
  on = function(name, f) on[name] = f end,
  every = function(_, f) every = f end,
  exec = function() asked = asked + 1; return { ok = true, stdout = provider .. "\n" } end,
  call = function(method, a)
    if method == "hosts.list" then return { hosts = { { id = "h1", label = "api-fix", endpoints = { "ssh://api-fix.rex-sandbox/x" } } } } end
    if method == "session.list" then return { sessions = { { session_id = "s1", label = label } } } end
    if method == "session.list_blocks" then return { blocks = blocks } end
    if method == "session.new_split" then
      local b, w = a.layout.block, nil
      for _, o in ipairs(blocks) do if o.block_id == a.anchor_id then w = o.window_id end end
      opened[#opened + 1] = b.label .. " in " .. w .. ":" .. table.concat(b.options.command, " ") .. (b.host and " on a host" or "")
      blocks[#blocks + 1] = { block_id = "a" .. #opened, label = b.label, window_id = w }
      return { block_ids = { "a" .. #opened } }
    end
    if method == "session.view" then
      local windows, seen = {}, {}
      for _, o in ipairs(blocks) do
        if not seen[o.window_id] then
          seen[o.window_id] = true
          windows[#windows + 1] = { window_id = o.window_id, focused_block_id = o.block_id }
        end
      end
      return { active_window_id = active, windows = windows }
    end
    if method == "session.zoom_block" then
      zoomed = a.block_id
      for _, o in ipairs(blocks) do if o.block_id == a.block_id then active = o.window_id end end
      return {}
    end
    if method == "session.focus_window" then active = a.window_id return {} end
    if method == "session.focus_block" then focused = a.block_id return {} end
    if method == "block.close" then
      closed[#closed + 1] = a.block_id
      for i, b in ipairs(blocks) do if b.block_id == a.block_id then table.remove(blocks, i) break end end
      return {}
    end
    error("not expected: " .. method)
  end,
}
do
  local rex = fake
$(cat "$here/bin/rex-sandbox-tabs.lua")
end
local function lost(b) (b or t1).availability = { state = "unavailable" }
  on.block_availability_changed({ session_id = "s1" }, { block_id = (b or t1).block_id, availability = { state = "unavailable" } }) end
local function back(b) (b or t1).availability = nil
  on.block_availability_changed({ session_id = "s1" }, { block_id = (b or t1).block_id }) end
local function is(what, got, want) assert(got == want, what .. ": " .. tostring(got) .. ", not " .. tostring(want)) end
$2
EOF
  out=$("$rex" config check "$tmp/init.lua" 2>&1) || fail "$1" "$(printf '%s\n' "$out" | grep -i error)"
  echo "ok ($1)"
}

tabs "asleep: a pane in the same tab covers it, and goes when the sandbox is back" '
  lost()
  is("opened", table.concat(opened, ","), "Asleep api-fix in w1:rex-sandbox asleep api-fix")
  is("enlarged", zoomed, "a1")
  back()
  is("closed", table.concat(closed, ","), "a1")
  is("the focus", focused, "t1")
  lost()
  is("asleep again", #opened, 2)'
tabs "two tabs: each is covered once, and you stay on yours" '
  local t2 = { block_id = "t2", label = "shell", host = "h1", window_id = "w2" }
  blocks[2] = t2
  active = "w2"
  t2.availability = { state = "unavailable" }
  lost() lost(t2)
  is("opened", #opened, 2)
  is("the tab in front", active, "w2")
  back()
  is("the other tab does not come forward", focused, nil)
  back(t2)
  is("closed", #closed, 2)
  is("the focus", focused, "t2")'
tabs "two panes in one tab: one cover" '
  local t2 = { block_id = "t2", label = "shell", host = "h1", window_id = "w1" }
  blocks[2] = t2
  lost() lost(t2)
  is("opened", #opened, 1)'
tabs "out of reach but not asleep: nothing, and asked again later" '
  provider = "awake"
  lost()
  is("opened", #opened, 0)
  provider = "asleep"
  every()
  is("opened later", #opened, 1)'
tabs "asleep before the helper started" '
  t1.availability = { state = "unavailable" }
  every() every()
  is("opened", #opened, 1)'
tabs "closed by you: it stays closed until the next sleep" '
  lost()
  table.remove(blocks, 2)
  every() every()
  is("opened", #opened, 1)
  back() lost()
  is("the next sleep", #opened, 2)'
tabs "a session that is not a sandbox's" '
  label = "work"
  lost()
  is("opened", #opened, 0)
  is("asked", asked, 0)'
tabs "awake: the provider is not asked every minute" '
  every() every()
  is("asked", asked, 0)'
tabs "its own tab is left on this computer" '
  on.block_created({ session_id = "s1" }, { block_id = "a1", flavor = "com.superlogical.terminal.shell", label = "Asleep api-fix" })
  is("asked", asked, 0)'

# ---- what the tab does

# asleep <1: a tab of the sandbox is left, 0: none> <how wake ends, one per try> <keys>: runs the tab. The calls
# of rex-sandbox land in $tmp/calls.
asleep() {
  rm -f "$tmp/calls"
  mkdir -p "$tmp/state/sessions"
  echo '{"name":"api-fix","id":"bx_1"}' >"$tmp/state/sessions/api-fix.json"
  printf '%b' "$3" | HERE="$here" LEFT=$1 ENDS=$2 T=$tmp REX_SANDBOX_HOME="$tmp/state" REX_BLOCK=block:1 bash -c '
    . "$HERE/bin/rex-sandbox" || exit 1
    fake_rex() { case "$*" in *hosts.list*) echo "{\"hosts\":[{\"id\":\"h1\",\"label\":\"api-fix\"}]}" ;;
      *"block ls"*) [ "$LEFT" = 1 ] && echo "{\"blocks\":[{\"host\":\"h1\"}]}" || echo "{\"blocks\":[{}]}" ;; esac; }
    fake_self() { echo "$*" >>"$T/calls"; n=$(($(wc -l <"$T/calls"))); e=$(echo "$ENDS" | cut -d" " -f"$n"); [ "$e" = 0 ] || echo "rex-sandbox: Boat said no" >&2; return "$e"; }
    sleep() { :; }
    REX=fake_rex SELF=fake_self
    cmd_asleep api-fix' >"$tmp/out" 2>&1 || fail "asleep" "$(cat "$tmp/out")"
}
calls() { [ -f "$tmp/calls" ] && tr '\n' ',' <"$tmp/calls" || true; }
asleep 1 0 ''
[ -z "$(calls)" ] && grep -q 'api-fix is asleep' "$tmp/out" || fail "no key" "$(calls)"
echo "ok (it says so, and wakes nothing by itself)"
asleep 1 0 'typed too much\n'
[ "$(calls)" = "wake api-fix," ] || fail "Enter" "$(calls)"
echo "ok (Enter wakes it)"
asleep 0 0 '\n'
[ "$(calls)" = "wake api-fix --into-tab," ] || fail "no tab left" "$(calls)"
echo "ok (no tab of the sandbox left: a new terminal takes its place)"
asleep 1 '1 0' '\n\n'
[ "$(calls)" = "wake api-fix,wake api-fix," ] && grep -q 'Boat said no' "$tmp/out" || fail "a wake that fails" "$(cat "$tmp/out")"
echo "ok (a wake that fails is said, and Enter tries again)"

# ---- the agent's conversation, in the sandbox

mkdir -p "$tmp/bin"
for a in claude jcode; do
  printf '#!/bin/sh\necho "$(basename "$0") $* in $(basename "$PWD")" >>"$HOME/ran"\ncp "$HOME/.config/rex-sandbox/agent-open" "$HOME/noted"\n' >"$tmp/bin/$a"
done
printf '#!/bin/sh\necho "${STOPPING:-running}"\n' >"$tmp/bin/systemctl"
chmod +x "$tmp/bin/"*
home=$tmp/home
mkdir -p "$home/.config/rex-sandbox" "$home/web" "$home/.jcode/sessions"
open=$home/.config/rex-sandbox/agent-open

# resume <the tab the note is of> <agent> [STOPPING=stopping]: a login shell came back in tab block:1.
resume() {
  rm -f "$home/ran" "$home/noted"
  printf '%s\n' "$1" "another-start" "$2" "$home/web" >"$open"
  env HOME="$home" PATH="$tmp/bin:$PATH" REX_BLOCK=block:1 ${3:+"$3"} bash "$here/sandbox/project.sh" --resume >/dev/null 2>&1 </dev/null
  sleep 1.5
}
ran() { cat "$home/ran" 2>/dev/null || true; }
resume block:1 claude
[ "$(ran)" = "claude --continue in web" ] || fail "claude" "$(ran)"
[ -s "$home/noted" ] && [ ! -e "$open" ] || fail "the note" "it has to be there while the agent is open, and gone once it was quit"
echo "ok (Claude Code continues its conversation, and the note goes when it is quit)"
echo "{\"id\":\"old\",\"working_dir\":\"$home/web\",\"parent_id\":null}" >"$home/.jcode/sessions/1.json"
echo "{\"id\":\"mine\",\"working_dir\":\"$home/web\",\"parent_id\":null}" >"$home/.jcode/sessions/2.json"
echo "{\"id\":\"child\",\"working_dir\":\"$home/web\",\"parent_id\":\"mine\"}" >"$home/.jcode/sessions/3.json"
echo "{\"id\":\"elsewhere\",\"working_dir\":\"/x\",\"parent_id\":null}" >"$home/.jcode/sessions/4.json"
for i in 1 2 3 4; do touch -t "20260101000$i" "$home/.jcode/sessions/$i.json"; done
# Many newer ones of other folders do not hide it.
for i in $(seq 60); do echo '{"id":"other","working_dir":"/x","parent_id":null}' >"$home/.jcode/sessions/n$i.json"; done
resume block:1 jcode
[ "$(ran)" = "jcode --resume mine in web" ] || fail "jcode" "$(ran)"
echo "ok (jcode opens the newest conversation of the project)"
resume block:2 claude
[ -z "$(ran)" ] && [ -e "$open" ] || fail "another tab" "$(ran)"
echo "ok (another tab opens nothing and leaves the note)"
resume block:1 claude STOPPING=stopping
[ -e "$open" ] || fail "a machine that is stopping" "the note is gone, so the agent would not come back"
echo "ok (an agent that ends with the machine is opened again next time)"

# The whole way: a session starts its agent, the machine goes, and Rex gives the tab a new login shell. Nothing
# here calls --resume: the line that project.sh put in the shell's profile has to.
home=$tmp/whole
mkdir -p "$home/.config/rex-sandbox"
cp "$here/sandbox/project.sh" "$home/.config/rex-sandbox/project.sh"
printf 'PATH="%s:$PATH"\n' "$tmp/bin" >"$home/.profile"
echo '{"repo":"","branch":"x","agent":"claude","task":"first","trusted":false}' >"$home/.config/rex-sandbox/project.json"
open=$home/.config/rex-sandbox/agent-open
# login <tab>: an interactive login shell, as Rex starts one, that ends at once.
login() { env -i HOME="$home" PATH="$PATH" TERM=dumb REX_BLOCK="$1" STOPPING=stopping bash -li </dev/null >/dev/null 2>&1 || true; }
env HOME="$home" PATH="$tmp/bin:$PATH" REX_BLOCK=block:1 STOPPING=stopping bash "$home/.config/rex-sandbox/project.sh" </dev/null >/dev/null 2>&1
sleep 1.5
[ "$(ran | sed 's/ in .*//')" = "claude -- first" ] && [ -e "$open" ] || fail "the whole way" "the agent was not started and noted: $(ran)"
rm "$home/ran"
login block:1
if [ -r /proc/sys/kernel/random/boot_id ]; then [ -z "$(ran)" ] || fail "the same start of the machine" "$(ran)"; fi
rm -f "$home/ran"
# Another start of the machine: the note is from a start with another id.
sed '2s/.*/another-start/' "$open" >"$open.new" && mv "$open.new" "$open"
login block:2
[ -z "$(ran)" ] || fail "the whole way" "another tab opened it: $(ran)"
login block:1
[ "$(ran | sed 's/ in .*//')" = "claude --continue" ] || fail "the whole way" "the login shell did not open the agent again: $(ran)"
echo "ok (the whole way: started, the machine gone, and opened again by the tab's own login shell)"
