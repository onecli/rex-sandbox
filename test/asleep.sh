#!/bin/sh
# A sandbox that falls asleep: the note that says so and wakes it (bin/rex-sandbox-tabs.lua, rex-sandbox asleep),
# the steps of a wake, and what is opened again on another machine (sandbox/remember.sh). Rex's server,
# the sandbox and the agents are pretend ones. Makes no sandbox, reaches nothing outside and changes nothing in
# your own config.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
rex=${REX:-rex}
command -v "$rex" >/dev/null 2>&1 || rex="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
tmp=$(mktemp -d)
# Every shell this test starts carries this mark as its name ($0), so the ones it left behind are found (stray)
# and, should the test stop halfway, are ended with it.
mark="rex-sandbox-test-asleep:$tmp"
stray() { ps -Aeo args | grep -F "$mark" | grep -vc grep || true; }
trap 'pkill -f "$mark" 2>/dev/null || true; rm -rf "$tmp"' EXIT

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
local program, ask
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
  every = function(s, f) if s == 20 then ask = f else every = f end end,
  exec = function() asked = asked + 1; return { ok = true, stdout = provider .. "\n" } end,
  call = function(method, a)
    if method == "hosts.list" then return { hosts = { { id = "h1", label = "api-fix", endpoints = { "ssh://api-fix.rex-sandbox/x" } } } } end
    if method == "session.list" then return { sessions = { { session_id = "s1", label = label } } } end
    if method == "session.set_label" then label = a.label return {} end
    if method == "session.list_blocks" and unread then return nil, "no answer" end
    if method == "session.list_blocks" then return { blocks = blocks } end
    if method == "session.new_split" then
      local b, w = a.layout.block, nil
      for _, o in ipairs(blocks) do if o.block_id == a.anchor_id then w = o.window_id end end
      opened[#opened + 1] = b.label .. " in " .. w .. ":" .. table.concat(b.options.command, " ") .. (b.host and " on a host" or "")
      blocks[#blocks + 1] = { block_id = "a" .. #opened, label = b.label, window_id = w }
      return { block_ids = { "a" .. #opened } }
    end
    if method == "block.method" then return program end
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
  is("the session", label, "⛵ api-fix 💤")
  every()
  is("the session, once", label, "⛵ api-fix 💤")
  back()
  is("the session", label, "⛵ api-fix")
  is("in the tab", panes("w1"), "t1")
  is("the focus", focus.w1, "t1")
  lost()
  is("asleep again", #opened, 2)'
tabs "the note runs under the name of the agent that was open, for its icon" '
  program = { foreground = { name = "claude", argv0 = "/usr/local/bin/claude" } }
  ask()
  program = nil
  ask()
  lost()
  is("opened", opened[1], "Asleep api-fix in w1:rex-sandbox asleep api-fix claude")
  back()
  program = { foreground = { name = "bash", argv0 = "-bash" } }
  ask()
  lost()
  is("a shell", opened[2], "Asleep api-fix in w1:rex-sandbox asleep api-fix")'
tabs "the name is known after the helper started again, too" '
  local f = io.open(fake.args.state .. "/sessions/api-fix.s1.programs", "w")
  f:write("t1 codex\n") f:close()
  lost()
  is("opened", opened[1], "Asleep api-fix in w1:rex-sandbox asleep api-fix codex")'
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
tabs "the tab of a session that is put away is left on this computer too" '
  on.block_created({ session_id = "s1" }, { block_id = "a1", flavor = "com.superlogical.terminal.shell", label = "Away web" })
  is("asked", asked, 0)
  is("opened", #opened, 0)'

# ---- what the tab does

# asleep <1: a tab of the sandbox is left, 0: none> <how wake ends, one per try> <keys>: runs the tab. The calls
# of rex-sandbox land in $tmp/calls.
cat >"$tmp/fake-self" <<'EOF'
#!/bin/sh
echo "$*" >>"$T/calls"
[ -z "${SLOW:-}" ] || { sleep 2; echo done >>"$T/calls"; }
e=$(echo "$ENDS" | cut -d" " -f"$(wc -l <"$T/calls" | tr -d ' ')")
[ "$e" = 0 ] || echo "rex-sandbox: Boat said no" >&2
exit "$e"
EOF
chmod +x "$tmp/fake-self"
asleep() {
  rm -f "$tmp/calls"
  mkdir -p "$tmp/state/sessions"
  echo '{"name":"api-fix","id":"bx_1"}' >"$tmp/state/sessions/api-fix.json"
  mkdir -p "$tmp/t"
  printf '%b' "$3" | HERE="$here" LEFT=$1 ENDS=$2 T=$tmp TMPDIR="$tmp/t" REX_SANDBOX_HOME="$tmp/state" REX_BLOCK=block:1 bash -c '
    . "$HERE/bin/rex-sandbox" || exit 1
    fake_rex() { case "$*" in *hosts.list*) echo "{\"hosts\":[{\"id\":\"h1\",\"label\":\"api-fix\"}]}" ;;
      *"block ls"*) [ "$LEFT" = 1 ] && echo "{\"blocks\":[{\"host\":\"h1\"}]}" || echo "{\"blocks\":[{}]}" ;; esac; }
    sleep() { :; }
    REX=fake_rex SELF=$T/fake-self
    cmd_asleep api-fix' "$mark" >"$tmp/out" 2>&1 || fail "asleep" "$(cat "$tmp/out")"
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

# The tab is over: the watcher that shows a wake's steps ended with it, and so did the note of a failed wake.
# Under bash 3.2 the watcher went on for good, with "sleep" out of the way here as a loop that never rests.
for _ in 1 2 3 4 5 6 7 8 9 10; do [ "$(stray)" = 0 ] && break; sleep 0.2; done
[ "$(stray)" = 0 ] || fail "nothing is left running" "$(ps -Aeo pid,ppid,args | grep -F "$mark" | grep -v grep | cut -c1-80)"
[ -z "$(ls "$tmp/t")" ] || fail "no file is left" "$(ls "$tmp/t")"
echo "ok (when the tab is over, its watcher has ended and its file is gone)"

# The note closes while the wake is under way, as when its terminal is back first: the wake goes on.
printf '\n' >"$tmp/enter"
# With a terminal of the sandbox left (1), as nearly always, and with none (0).
for left in 1 0; do
rm -f "$tmp/calls"
SLOW=1 HERE="$here" LEFT=$left ENDS="0 0" T=$tmp TMPDIR="$tmp/t" REX_SANDBOX_HOME="$tmp/state" perl -e '
  use POSIX; my $p = fork; if (!$p) { POSIX::setsid(); exec @ARGV }
  for (1 .. 150) { last if -s "$ENV{T}/calls"; select(undef, undef, undef, 0.1) }
  kill "HUP", -$p; kill "KILL", -$p; waitpid $p, 0' bash -c '
  . "$HERE/bin/rex-sandbox"; fake_rex() { case "$*" in *hosts.list*) echo "{\"hosts\":[{\"id\":\"h1\",\"label\":\"api-fix\"}]}" ;;
    *"block ls"*) [ "$LEFT" = 1 ] && echo "{\"blocks\":[{\"host\":\"h1\"}]}" || echo "{\"blocks\":[{}]}" ;; esac; }
  REX=fake_rex SELF=$T/fake-self; cmd_asleep api-fix <"$T/enter"' "$mark" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do case "$(calls)" in *done,) break ;; esac; sleep 1; done
want="wake api-fix,done,"
[ "$left" = 1 ] || want="wake api-fix --into-tab,done,"
[ "$(calls)" = "$want" ] || fail "the note closes first" "$(calls)"
done
[ "$(stray)" = 0 ] || fail "nothing is left running after a tab that was closed" "$(ps -Aeo pid,ppid,args | grep -F "$mark" | grep -v grep | cut -c1-80)"
echo "ok (the note closes first: the wake goes on)"

# Under the name of the program that was open: perl holds the terminal under that name while the note runs.
printf '#!/bin/sh\nps -o args= -p "$PPID" >"%s/seen"\necho "$*" >>"%s/seen"\nexit 4\n' "$tmp" "$tmp" >"$tmp/self"
chmod +x "$tmp/self"
rc=0
HERE="$here" T="$tmp" REX_SANDBOX_HOME="$tmp/state" bash -c '. "$HERE/bin/rex-sandbox"; SELF=$T/self; cmd_asleep api-fix claude' >/dev/null 2>&1 </dev/null || rc=$?
[ "$rc" = 4 ] && grep -q '^claude ' "$tmp/seen" && grep -qx 'asleep api-fix' "$tmp/seen" || fail "the program's name" "$rc $(cat "$tmp/seen")"
echo "ok (the note runs under the program's name, and ends as it does)"

# ---- what keeps the sandbox awake

cg=$tmp/cg/user.slice/user-$(id -u).slice/user@$(id -u).service/app.slice
mkdir -p "$cg/rex.service" "$cg/rex-sandbox-keep-12.service" "$cg/other.service"
for u in "rex 100" "rex-sandbox-keep-12 20" "other 7000"; do printf 'usage_usec %s\nuser_usec 1\n' "${u#* }" >"$cg/${u% *}.service/cpu.stat"; done
used=$(CGROUPS="$tmp/cg" bash -c "$(grep -E '^(CG=|cpu_usec\(\))' "$here/sandbox/rex-sandbox-watch"); cpu_usec")
[ "$used" = 120 ] || fail "activity" "$used"
echo "ok (what was started again counts as activity, other services do not)"

# ---- the steps of a wake

steps() { # <what sessions/api-fix.waking holds, "" for no file>: what the note shows, half a second after its first words
  rm -f "$tmp/state/sessions/api-fix.waking"
  [ -z "$1" ] || printf -- "$1" >"$tmp/state/sessions/api-fix.waking"
  : >"$tmp/out"
  HERE="$here" T="$tmp" REX_SANDBOX_HOME="$tmp/state" bash -c '. "$HERE/bin/rex-sandbox"; now_ms() { echo 9000; }
    (wake_view api-fix; echo "ended $?") & p=$!
    # A busy machine can take longer than that to say anything.
    for _ in $(seq 100); do [ ! -s "$T/out" ] || break; sleep 0.1; done; sleep 0.5; kill $p 2>/dev/null; wait $p 2>/dev/null; true' >"$tmp/out" 2>&1
}
steps ''
grep -q '^ended 1$' "$tmp/out" || fail "no wake" "$(cat "$tmp/out")"
steps '1000 start\n3500 vault\n'
grep -q 'Boat starts the sandbox .*2.5 s' "$tmp/out" && grep -q 'The vault connects' "$tmp/out" && ! grep -q 'ended' "$tmp/out" || fail "steps" "$(cat "$tmp/out")"
! grep -q 'long sleep' "$tmp/out" || fail "the hint" "it shows at once"
steps '-60000 start\n'
grep -q 'Boat starts the sandbox .*69.0 s (after a long sleep' "$tmp/out" && ! grep -q 'ended' "$tmp/out" || fail "a slow start" "$(cat "$tmp/out")"
steps '-240000 start\n'
grep -q '^ended 1$' "$tmp/out" || fail "an old wake" "$(cat "$tmp/out")"
echo "ok (the steps of a wake show while it is under way, with how long each took)"

# ---- what was open, opened again (sandbox/remember.sh)

mkdir -p "$tmp/bin"
for a in claude jcode codex opencode pi cursor-agent; do
  printf '#!/bin/sh\necho "$(basename "$0") $* in $(basename "$PWD")" >>"$HOME/ran"\necho "${JCODE_MERMAID_PICKER_PROBE:-}" >"$HOME/images"\necho "${SSH_TTY:-} ${JCODE_PERF_TIER:-}" >"$HOME/remote"\n' >"$tmp/bin/$a"
done
printf '#!/bin/sh\necho "${STOPPING:-running}"\n' >"$tmp/bin/systemctl"
printf '#!/bin/sh\necho /dev/pts/7\n' >"$tmp/bin/tty"
chmod +x "$tmp/bin/"*
home=$tmp/home
note=$home/.config/rex-sandbox/open
mkdir -p "$home/.config/rex-sandbox" "$home/web" "$home/.claude/projects/web"
touch "$home/.claude/projects/web/abc-1.jsonl"
cp "$here/sandbox/remember.sh" "$home/.config/rex-sandbox/remember.sh"
printf 'PATH="%s:$PATH"\n' "$tmp/bin" >"$home/.profile"
echo 'bash ~/.config/rex-sandbox/project.sh --resume # older' >>"$home/.profile"
remember() { env HOME="$home" PATH="$tmp/bin:$PATH" BOOT_ID="$tmp/boot" ${3:+"$3"} bash "$here/sandbox/remember.sh" "$1" ${2:+"$2"}; }
echo now >"$tmp/boot"
remember hook && remember hook
[ "$(grep -c 'remember.sh back' "$home/.profile")" = 1 ] && ! grep -q -- --resume "$home/.profile" || fail "the profile" "$(cat "$home/.profile")"
echo "ok (the login shell gets its line once, and the older one goes)"

# images <TERM_PROGRAM> [value of your own]: what a login shell there tells jcode about images
images() {
  echo 'echo "images=${JCODE_MERMAID_PICKER_PROBE:-}"' |
    env -i HOME="$home" PATH="$PATH" TERM=dumb TERM_PROGRAM="$1" ${2:+JCODE_MERMAID_PICKER_PROBE="$2"} bash -li 2>/dev/null | grep '^images='
}
[ "$(grep -c JCODE_MERMAID_PICKER_PROBE "$home/.profile")" = 1 ] || fail "images" "$(cat "$home/.profile")"
[ "$(images rex)" = images=1 ] && [ "$(images rex 0)" = images=0 ] && [ "$(images other)" = images= ] ||
  fail "images" "rex: $(images rex), your own: $(images rex 0), another terminal: $(images other)"
echo "ok (jcode in a Rex terminal asks it for images, unless you said otherwise)"
# A sandbox of before this has only the line that opens the agent again. It gets the new one too.
grep -v JCODE_MERMAID_PICKER_PROBE "$home/.profile" >"$tmp/profile" && cat "$tmp/profile" >"$home/.profile"
remember hook
[ "$(images rex)" = images=1 ] && [ "$(grep -c 'remember.sh back' "$home/.profile")" = 1 ] || fail "images, an older sandbox" "$(cat "$home/.profile")"
echo "ok (an older sandbox gets that at its next wake)"

# remote <TERM_PROGRAM> [an SSH_TTY that is there]: whether a program there knows its terminal is on your computer
remote() {
  echo 'echo "remote=${SSH_TTY:-} ${JCODE_PERF_TIER:-}"' |
    env -i HOME="$home" PATH="$PATH" TERM=dumb TERM_PROGRAM="$1" ${2:+SSH_TTY="$2"} bash -li 2>/dev/null | grep '^remote='
}
remember hook
[ "$(grep -c 'export SSH_TTY' "$home/.profile")" = 1 ] || fail "copying" "$(cat "$home/.profile")"
[ "$(remote rex)" = "remote=/dev/pts/7 reduced" ] && [ "$(remote rex /dev/pts/1)" = "remote=/dev/pts/1 reduced" ] && [ "$(remote other)" = "remote= " ] ||
  fail "copying" "rex: $(remote rex), over ssh: $(remote rex /dev/pts/1), another terminal: $(remote other)"
echo "ok (a program in a Rex terminal knows it is on your computer, so what you copy gets there)"

# open <terminal> <start> <folder> <kind> <what> <options>: a line of the note
open() { printf '%s\037%s\037%s\037%s\037%s\037%s\n' "$@"; }
# login <terminal>: a login shell, as Rex starts one, that says where it is and ends. What it ran lands in $home/ran.
login() {
  rm -f "$home/ran"
  echo 'echo "at $(basename "$PWD")"' | env -i HOME="$home" PATH="$PATH" LAZY="${LAZY:-}" TERM=dumb BOOT_ID="$tmp/boot" REX_BLOCK="$1" bash -li >"$tmp/out" 2>/dev/null || true
}
ran() { cat "$home/ran" 2>/dev/null || true; }
{
  open block:1 before "$home/web" claude abc-1 "--model opus[1m] --permission-mode auto"
  open block:2 before "$home/web" jcode session_x_1 ""
  open block:3 before "$home/web" run "pnpm dev" ""
  open block:4 before "$home/gone" "" "" ""
  open block:5 now "$home/web" claude abc-1 ""
  open block:6 before "$home/web" claude 'x;touch /tmp/no' ""
  open block:10 before "$tmp/lazy/retired/home/web" claude abc-1 ""
} >"$note"
login block:1
[ "$(ran)" = "claude --resume abc-1 --model opus[1m] --permission-mode auto in web" ] || fail "claude" "$(ran)"
grep -q '^at web$' "$tmp/out" || fail "claude" "the shell after it is not in its folder: $(cat "$tmp/out")"
login block:1
[ -z "$(ran)" ] || fail "claude" "opened twice: $(ran)"
echo "ok (Claude Code: the same conversation, folder and options, once)"
login block:2
[ "$(ran)" = "jcode --resume session_x_1 in web" ] || fail "jcode" "$(ran)"
echo "ok (jcode: the same conversation)"
[ "$(cat "$home/images")" = 1 ] || fail "jcode, images" "opened again without them"
echo "ok (jcode: with images)"
[ "$(cat "$home/remote")" = "/dev/pts/7 reduced" ] || fail "jcode, copying" "opened again as if its terminal were in the sandbox"
echo "ok (jcode: what you copy reaches your computer)"
{
  open block:11 before "$home/web" codex 0198aaaa-bbbb-cccc-dddd-eeeeffff0000 "--sandbox workspace-write"
  open block:12 before "$home/web" codex "" ""
  open block:13 before "$home/web" opencode "" "--model a/b"
  open block:14 before "$home/web" pi "" ""
  open block:15 before "$home/web" cursor-agent "" ""
} >>"$note"
want() { login "$1"; [ "$(ran)" = "$2 in web" ] || fail "$1" "$(ran)"; }
want block:11 "codex resume 0198aaaa-bbbb-cccc-dddd-eeeeffff0000 --sandbox workspace-write"
want block:12 "codex resume --last"
want block:13 "opencode --continue --model a/b"
want block:14 "pi --continue"
want block:15 "cursor-agent --continue"
echo "ok (Codex, OpenCode, Pi and Cursor continue theirs, with their options)"
cp "$tmp/bin/pi" "$tmp/pi"
printf '#!/bin/sh\necho "pi $*" >>"$HOME/ran"\n[ $# = 0 ]\n' >"$tmp/bin/pi"
open block:16 before "$home/web" pi "" "" >>"$note"
login block:16
[ "$(ran | tr '\n' ,)" = "pi --continue,pi ," ] || fail "no conversation yet" "$(ran)"
mv "$tmp/pi" "$tmp/bin/pi"
echo "ok (an agent with no conversation yet just opens)"
login block:3
[ -z "$(ran)" ] && grep -q 'pnpm dev' "$tmp/out" && grep -q '^at web$' "$tmp/out" || fail "a program" "$(cat "$tmp/out")"
echo "ok (another program is named and not started, in its folder)"
login block:4
grep -q '^at home$' "$tmp/out" || fail "a folder that is gone" "$(cat "$tmp/out")"
login block:5
[ -z "$(ran)" ] || fail "the same start of the machine" "$(ran)"
login block:6
[ "$(ran)" = "claude --continue in web" ] || fail "an odd conversation id" "$(ran)"
LAZY="$tmp/lazy" login block:10
[ "$(ran)" = "claude --resume abc-1 in web" ] || fail "the name a folder had on the last machine" "$(ran)"
login block:9
[ -z "$(ran)" ] || fail "a new terminal" "$(ran)"
echo "ok (a folder that is gone or was renamed, the same start of the machine, an odd id, a new terminal)"

# The list of what starts again.
cat >"$tmp/bin/systemd-run" <<'EOF'
#!/bin/sh
while [ "$1" != bash ]; do
  case "$1" in --working-directory=*) cd "${1#*=}" || exit 1 ;; esac
  shift
done
"$@"
EOF
chmod +x "$tmp/bin/systemd-run"
mkdir -p "$home/a b" "$home/c"
(cd "$home/a b" && remember keep 'echo one >started' && remember keep 'echo one >started') >/dev/null
(cd "$home/c" && remember keep 'exit 3' && remember keep 'pwd >started; echo said') >/dev/null
[ "$(wc -l <"$home/.config/rex-sandbox/keep" | tr -d ' ')" = 3 ] || fail "keep" "$(cat "$home/.config/rex-sandbox/keep")"
rm -f "$note.since"
remember save
[ ! -e "$home/c/started" ] || fail "keep" "started although the sandbox was never away"
remember save
echo later >"$tmp/boot"
remember save
[ -e "$home/a b/started" ] && [ "$(basename "$(cat "$home/c/started")")" = c ] || fail "keep" "not started: $(ls "$home/a b" "$home/c")"
grep -q said "$home"/.config/rex-sandbox/keep-*.log || fail "keep" "no log"
rm "$home/c/started"
remember save
[ ! -e "$home/c/started" ] || fail "keep" "started twice on one machine"
(cd "$home/c" && remember drop)
[ "$(remember kept | cut -f1,2)" = "$(printf '%s\techo one >started' "$(cd "$home/a b" && pwd)")" ] || fail "drop" "$(remember kept)"
# From a folder that has its other name.
mkdir -p "$tmp/lazy/retired/home/c"
(cd "$tmp/lazy/retired/home/c" && LAZY="$(cd "$tmp/lazy" && pwd)" remember keep 'echo x') >/dev/null
remember kept | grep -q "^$home/c	echo x" || fail "keep" "the folder's name: $(remember kept)"
(cd "$tmp/lazy/retired/home/c" && LAZY="$(cd "$tmp/lazy" && pwd)" remember drop)
! remember kept | grep -q 'echo x' || fail "drop" "the folder's name: $(remember kept)"
printf '#!/bin/sh\nprintf "%%s|" "$@" >args\n' >"$home/c/say"
chmod +x "$home/c/say"
(cd "$home/c" && env HOME="$home" PATH="$tmp/bin:$PATH" BOOT_ID="$tmp/boot" bash "$here/sandbox/remember.sh" keep ./say 'hello world' '$x;' >/dev/null)
echo third >"$tmp/boot"
mv "$tmp/bin/systemd-run" "$tmp/systemd-run"
printf '#!/bin/sh\necho no bus >&2; exit 1\n' >"$tmp/bin/systemd-run"
chmod +x "$tmp/bin/systemd-run"
remember save
grep -q 'no bus' "$home"/.config/rex-sandbox/keep-*.log || fail "keep" "a start that failed is not said"
mv "$tmp/systemd-run" "$tmp/bin/systemd-run"
remember save
[ "$(cat "$home/c/args" 2>/dev/null)" = 'hello world|$x;|' ] || fail "keep" "not tried again, or its arguments changed: $(cat "$home/c/args" 2>/dev/null)"
echo "ok (a start that failed is tried again, and arguments stay as they were)"
echo now >"$tmp/boot"
rm -f "$note.since" "$home"/.config/rex-sandbox/keep*
echo "ok (what is on the list starts once on each new machine, each in its folder, and one that fails stops no other)"

# Noting it reads /proc, so on Linux only (CI runs both).
if [ -r /proc/self/environ ] && command -v script >/dev/null 2>&1; then
  cat >"$tmp/bin/claude" <<'EOF'
#!/bin/sh
mkdir -p "$HOME/.claude/sessions"
echo '{"sessionId":"abc-1"}' >"$HOME/.claude/sessions/$$.json"
sleep 5
EOF
  rm -f "$note"
  open block:8 before "$home/web" claude abc-1 "" >"$note"
  # shellcheck disable=SC2016
  env HOME="$home" PATH="$tmp/bin:$PATH" REX_BLOCK=block:7 script -qec 'bash -c "(cd $HOME/web; claude --model opus --resume abc-1 -- --effort; true); true"' /dev/null >/dev/null 2>&1 </dev/null &
  sleep 1.5
  remember save "" STOPPING=stopping
  ! grep -q block:7 "$note" || fail "a machine that stops" "it was noted"
  remember save
  [ "$(grep block:7 "$note")" = "$(open block:7 now "$home/web" claude abc-1 "--model opus")" ] || fail "noting" "$(tr '\037' '|' <"$note")"
  echo "ok (what is open is noted: the conversation, the folder and the options, not the task)"
  wait
  grep -q block:8 "$note" || fail "noting" "a terminal that is not back yet was forgotten"
  echo "now $(($(date +%s) - 700))" >"$note.since"
  remember save
  ! grep -q block:8 "$note" || fail "noting" "a terminal that never came back is kept for good"
  echo "ok (a terminal that is not back yet is remembered for ten minutes on the new machine)"
  # Each agent as it runs: the program in front of a login shell. Codex keeps its conversation's file open, and
  # Cursor is node under another name.
  id=0198aaaa-bbbb-cccc-dddd-eeeeffff0000
  printf '#!/bin/bash\nexec 7>"$HOME/rollout-2026-12-28T10-00-00-%s.jsonl"\nsleep 4\n' "$id" >"$tmp/bin/codex"
  for a in opencode pi; do printf '#!/bin/sh\nsleep 4\n' >"$tmp/bin/$a"; done
  printf '#!/bin/bash\nexec -a /x/bin/cursor-agent sleep 4\n' >"$tmp/bin/cursor-agent"
  noted() { # <agent and options> <what the note has after the folder>
    rm -f "$note"
    env HOME="$home" PATH="$tmp/bin:$PATH" REX_BLOCK=block:7 A="$1" script -qec 'bash -c "cd $HOME/web; eval \"$A\"; true"' /dev/null >/dev/null 2>&1 </dev/null &
    sleep 1
    remember save
    [ "$(cut -d"$(printf '\037')" -f3- "$note" | tr '\037' '|')" = "$home/web|$2" ] || fail "noting ${1%% *}" "$(tr '\037' '|' <"$note")"
    wait
  }
  noted "codex --sandbox read-only fix-it" "codex|$id|--sandbox read-only"
  noted "opencode --model a/b" "opencode||--model a/b"
  noted "pi --provider x hello" "pi||--provider x"
  noted "cursor-agent" "cursor-agent||"
  # From a home folder that Boat swapped away: noted by the name it has on every machine.
  mkdir -p "$tmp/lazy/retired/home/web"
  export LAZY="$tmp/lazy"
  noted "cd $tmp/lazy/retired/home/web && pi" "pi||"
  unset LAZY
  echo "ok (Codex, OpenCode, Pi and Cursor are noted as they run)"
fi
