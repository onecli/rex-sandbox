#!/bin/sh
# A sandbox that falls asleep: the note that says so and wakes it (bin/rex-sandbox-tabs.lua, rex-sandbox asleep),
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

# ---- when the note comes and goes

# tabs <case> <Lua that plays the events and checks what was asked of Rex>. The helper runs with a pretend
# Rex: session s1 is api-fix's, with one terminal t1 on its host, in the tab w1. "provider" is what rex-sandbox state answers.
tabs() {
  rm -rf "$tmp/sessions" && mkdir -p "$tmp/sessions"
  cat >"$tmp/init.lua" <<EOF
local on, every, opened, closed, asked, active = {}, nil, {}, {}, 0, "w1"
local provider = "asleep"
local t1 = { block_id = "t1", label = "shell", host = "h1", window_id = "w1" }
local blocks = { t1 }
-- The pane with the focus and the enlarged one, by tab.
local focus, zoom = { w1 = "t1" }, {}
local function tab_of(id) for _, o in ipairs(blocks) do if o.block_id == id then return o.window_id end end end
-- A pane that leaves its tab has neither the focus nor the size of the tab any more.
local function leave(id)
  for _, o in ipairs(blocks) do
    if o.block_id == id and o.window_id then
      if zoom[o.window_id] == id then zoom[o.window_id] = nil end
      if focus[o.window_id] == id then focus[o.window_id] = nil end
      o.window_id = nil
    end
  end
end
local function panes(w)
  local t = {}
  for _, o in ipairs(blocks) do if o.window_id == w then t[#t + 1] = o.block_id end end
  table.sort(t)
  return table.concat(t, " ")
end
local refuse, unread, stuck = false, false, false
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
    if method == "session.list_blocks" and unread then return nil, "no answer" end
    if method == "session.list_blocks" then return { blocks = blocks } end
    if method == "session.new_split" then
      local b, w = a.layout.block, nil
      for _, o in ipairs(blocks) do if o.block_id == a.anchor_id then w = o.window_id end end
      opened[#opened + 1] = b.label .. " in " .. w .. ":" .. table.concat(b.options.command, " ") .. (b.host and " on a host" or "")
      blocks[#blocks + 1] = { block_id = "a" .. #opened, label = b.label, window_id = w }
      return { block_ids = { "a" .. #opened } }
    end
    if method == "session.new_window" then
      opened[#opened + 1] = a.layout.block.label .. " in a new tab"
      blocks[#blocks + 1] = { block_id = "a" .. #opened, label = a.layout.block.label, window_id = "n" .. #opened }
      return { block_ids = { "a" .. #opened } }
    end
    if method == "session.detach_block" then
      if refuse then return nil, "refused" end
      leave(a.block_id)
      return {}
    end
    if method == "session.move_block" then
      assert(tab_of(a.anchor_block_id), "the anchor is not in a tab")
      for _, o in ipairs(blocks) do if o.block_id == a.block_id then o.window_id = tab_of(a.anchor_block_id) end end
      return {}
    end
    if method == "session.view" then
      local windows, seen = {}, {}
      for _, o in ipairs(blocks) do
        if o.window_id and not seen[o.window_id] then
          seen[o.window_id] = true
          windows[#windows + 1] = { window_id = o.window_id, focused_block_id = focus[o.window_id] or o.block_id, zoomed_block_id = zoom[o.window_id] }
        end
      end
      return { active_window_id = active, windows = windows }
    end
    if method == "session.zoom_block" then
      active = tab_of(a.block_id)
      focus[active], zoom[active] = a.block_id, a.block_id
      return {}
    end
    if method == "session.focus_window" then active = a.window_id return {} end
    if method == "session.focus_block" then active = tab_of(a.block_id) focus[active] = a.block_id return {} end
    if method == "block.close" and stuck then return nil, "no answer" end
    if method == "block.close" then
      closed[#closed + 1] = a.block_id
      leave(a.block_id)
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

tabs "asleep: a note takes the terminal's place, and gives it back" '
  lost()
  is("opened", table.concat(opened, ","), "Asleep api-fix in w1:rex-sandbox asleep api-fix")
  is("in the tab", panes("w1"), "a1")
  is("the focus", focus.w1, "a1")
  back()
  is("in the tab", panes("w1"), "t1")
  is("the focus", focus.w1, "t1")
  lost()
  is("asleep again", #opened, 2)'
tabs "two tabs: each has its note, and you stay on yours" '
  local t2 = { block_id = "t2", label = "shell", host = "h1", window_id = "w2" }
  blocks[2], focus.w2, active = t2, "t2", "w2"
  lost() lost(t2)
  is("the first", panes("w1"), "a1")
  is("the second", panes("w2"), "a2")
  is("the tab in front", active, "w2")
  back()
  is("the tab in front", active, "w2")
  back(t2)
  is("the first", panes("w1"), "t1")
  is("the second", panes("w2"), "t2")
  is("the tab in front", active, "w2")'
tabs "two panes in a tab in the background: each has its note, and the enlarged one stays so" '
  local t2 = { block_id = "t2", label = "shell", host = "h1", window_id = "w1" }
  local t3 = { block_id = "t3", label = "shell", window_id = "w2" }
  blocks = { t1, t2, t3 }
  focus.w1, zoom.w1, focus.w2, active = "t2", "t2", "t3", "w2"
  lost() lost(t2)
  is("in the tab", panes("w1"), "a1 a2")
  is("enlarged", zoom.w1, "a2")
  back() back(t2)
  is("in the tab", panes("w1"), "t1 t2")
  is("enlarged", zoom.w1, "t2")
  is("the focus", focus.w1, "t2")
  is("the tab in front", active, "w2")'
tabs "a pane on your computer in the same tab is left alone" '
  blocks[2] = { block_id = "mine", label = "shell", window_id = "w1" }
  focus.w1 = "mine"
  lost()
  is("in the tab", panes("w1"), "a1 mine")
  back()
  is("in the tab", panes("w1"), "mine t1")
  is("the focus", focus.w1, "mine")'
tabs "a note that was put beside the terminal by an older version takes its place" '
  blocks[2] = { block_id = "old", label = "Asleep api-fix", window_id = "w1" }
  lost()
  is("opened", #opened, 0)
  is("in the tab", panes("w1"), "old")
  back()
  is("in the tab", panes("w1"), "t1")'
tabs "Rex does not take the terminal out: no second note, and the note goes when it is back" '
  refuse = true
  lost() every() every()
  is("in the tab", panes("w1"), "a1 t1")
  back()
  is("in the tab", panes("w1"), "t1")'
tabs "Rex does not answer once: the terminal still comes back" '
  lost()
  unread = true
  every()
  unread = false
  back()
  is("in the tab", panes("w1"), "t1")'
tabs "the note does not close at first: the next look closes it" '
  lost()
  stuck = true
  back()
  is("in the tab", panes("w1"), "a1 t1")
  stuck = false
  every()
  is("in the tab", panes("w1"), "t1")'
tabs "the same sandbox on another Rex server: its terminals are not forgotten" '
  lost()
  local f = io.open(fake.args.state .. "/sessions/api-fix.s2.asleep", "w")
  f:write("t9 a9\\n") f:close()
  back()
  f = io.open(fake.args.state .. "/sessions/api-fix.s2.asleep")
  is("the other file", f and f:read("*a"), "t9 a9\\n")
  is("its own file", io.open(fake.args.state .. "/sessions/api-fix.s1.asleep"), nil)'
tabs "it woke while the helper was not there: the next look puts the terminal back" '
  lost()
  t1.availability = nil
  every()
  is("in the tab", panes("w1"), "t1")'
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
tabs "closed by you: no other note, and the terminal gets a tab once it is awake" '
  lost()
  fake.call("block.close", { block_id = "a1" })
  table.remove(blocks, 2)
  every() every()
  is("opened", #opened, 1)
  back()
  is("in a new tab", panes("n2"), "t1")'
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
