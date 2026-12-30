#!/bin/sh
# A session that is put away: its sandbox sleeps, its Rex session is closed and a tab in the session "Done" stands
# for it, and it comes back with its tabs (rex-sandbox away, back, away-note and wake's rex_back), each with what
# was open in it (sandbox/remember.sh). Rex's server, the provider, the sandbox and the agents are pretend ones.
# Makes no sandbox, reaches nothing outside and changes nothing in your own config.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
# Every shell this test starts carries this mark as its name ($0), so one it left behind is ended with it.
mark="rex-sandbox-test-away:$tmp"
trap 'pkill -f "$mark" 2>/dev/null || true; rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL ($1): $2" >&2
  exit 1
}

# ---- in the sandbox: what was open is kept for the terminal that stands for it (sandbox/remember.sh)

mkdir -p "$tmp/bin"
for a in claude jcode; do
  printf '#!/bin/sh\necho "$(basename "$0") $* in $(basename "$PWD")" >>"$HOME/ran"\n' >"$tmp/bin/$a"
done
printf '#!/bin/sh\necho running\n' >"$tmp/bin/systemctl"
printf '#!/bin/sh\necho /dev/pts/7\n' >"$tmp/bin/tty"
# The sandbox's own Rex, which is asked to close the terminals of before. It has one session, and notes what it is asked.
cat >"$tmp/bin/rex" <<EOF
#!/bin/sh
echo "\$*" >>"$tmp/rex-asked"
case "\$*" in *"ls --json"*) echo '{"sessions":[{"session_id":"s9"}]}' ;; esac
EOF
chmod +x "$tmp/bin/"*
home=$tmp/home
note=$home/.config/rex-sandbox/open
mkdir -p "$home/.config/rex-sandbox" "$home/web" "$home/.claude/projects/web"
touch "$home/.claude/projects/web/abc-1.jsonl"
cp "$here/sandbox/remember.sh" "$home/.config/rex-sandbox/remember.sh"
printf 'PATH="%s:$PATH"\n' "$tmp/bin" >"$home/.profile"
echo now >"$tmp/boot"
remember() { env HOME="$home" PATH="$tmp/bin:$PATH" BOOT_ID="$tmp/boot" bash "$here/sandbox/remember.sh" "$@" 2>/dev/null; }
remember hook
# open <terminal> <start> <folder> <kind> <what> <options>: a line of the note
open() { printf '%s\037%s\037%s\037%s\037%s\037%s\n' "$@"; }
lines() { tr '\037' '|' <"$note"; }
# login <terminal> <the one it stands for>: a login shell, as Rex starts one, that says where it is and ends. What
# it ran lands in $home/ran.
login() {
  rm -f "$home/ran"
  echo 'echo "at $(basename "$PWD")"' | env -i HOME="$home" PATH="$PATH" TERM=dumb BOOT_ID="$tmp/boot" REX_BLOCK="$1" REX_SANDBOX_WAS="$2" bash -li >"$tmp/out" 2>/dev/null || true
}
ran() { cat "$home/ran" 2>/dev/null || true; }

# A terminal has one name on your computer (m here) and another in the sandbox (r), which Rex makes right after it.
{
  open block:0900-r0 before "$home/web" jcode session_old ""
  open block:1001-r1 before "$home/web" claude abc-1 "--model opus"
  open block:1003-r2 before "$home/web" jcode session_x_1 ""
} >"$note"
got=$(remember away block:1002-m2 block:1000-m1)
[ "$got" = "away 2" ] || fail "away" "it answered: $got"
want=$(
  open away:block:1000-m1 before "$home/web" claude abc-1 "--model opus"
  open away:block:1002-m2 before "$home/web" jcode session_x_1 ""
  open block:0900-r0 before "$home/web" jcode session_old ""
)
[ "$(cat "$note")" = "$want" ] || fail "away" "$(lines)"
echo "ok (what is open in a session's terminals is kept under their names on your computer, and an older terminal is left alone)"

# Rex did not make the tab in Done, so the terminals still run: asked again, they are noted as they are now.
cp "$note" "$tmp/first"
{
  cat "$tmp/first"
  open block:1001-r1 before "$home/web" claude abc-2 "--model opus"
  open block:1003-r2 before "$home/web" jcode session_x_1 ""
} >"$note"
got=$(remember away block:1002-m2 block:1000-m1)
[ "$got" = "away 2" ] && [ "$(grep -c '^away:' "$note")" = 2 ] && grep '^away:block:1000-m1' "$note" | grep -q abc-2 || fail "away, again" "$got $(lines)"
echo "ok (put away again after a try that failed: each terminal is noted once, as it is now)"
cp "$tmp/first" "$note"

echo "now $(($(date +%s) - 700))" >"$note.since"
remember save
grep -q '^away:block:1000-m1' "$note" && grep -q '^away:block:1002-m2' "$note" || fail "kept" "a kept line was forgotten: $(lines)"
! grep -q '^block:0900-r0' "$note" || fail "kept" "this test is wrong: a line that is not kept outlived its ten minutes"
echo "ok (it is kept for as long as the session is away, not for ten minutes)"
rm -f "$note.since"

login block:1101-new block:1000-m1
[ "$(ran)" = "claude --resume abc-1 --model opus in web" ] || fail "back" "$(ran)"
grep -q '^at web$' "$tmp/out" || fail "back" "the shell after it is not in its folder: $(cat "$tmp/out")"
! grep -q '^away:block:1000-m1' "$note" || fail "back" "the line was not taken: $(lines)"
login block:1101-new block:1000-m1
[ -z "$(ran)" ] || fail "back" "opened twice: $(ran)"
echo "ok (the terminal that stands for one opens its conversation, in its folder and with its options, once)"
# Rex refused the second tab, and the session was closed: the first one's line is there for the next try.
cp "$note" "$tmp/first"
got=$(remember away --end block:1000-m1 block:1002-m2)
[ "$got" = "away 2" ] && [ "$(grep -c '^taken:' "$note")" = 0 ] || fail "taken, then closed" "$got $(lines)"
login block:1102-new block:1000-m1
[ "$(ran)" = "claude --resume abc-1 --model opus in web" ] || fail "taken, then closed" "$(ran)"
echo "ok (a tab that was back and closed again before the rest came opens its conversation at the next try)"
cp "$tmp/first" "$note"

open away:block:1004-m3 now "$home/web" jcode session_z_3 "" >>"$note"
login block:1103-new block:1004-m3
[ "$(ran)" = "jcode --resume session_z_3 in web" ] || fail "the same start" "$(ran)"
echo "ok (also when the machine did not start anew in between)"

login block:1105-new block:nothing
[ -z "$(ran)" ] || fail "nothing kept" "$(ran)"
login block:1105-new "x;touch $tmp/no"
[ -z "$(ran)" ] && [ ! -e "$tmp/no" ] || fail "a name that is no name" "$(ran)"
echo "ok (one that stands for nothing that is kept is a plain terminal)"

{
  open block:2001-r1 before "$home/web" jcode session_a ""
  open block:2003-r2 before "$home/web" jcode session_b ""
} >"$note"
cp "$note" "$tmp/unchanged"
rm -f "$tmp/rex-asked"
got=$(remember away --end block:2000-m1)
[ "$got" = "extra terminals" ] && cmp -s "$note" "$tmp/unchanged" && ! grep -q block.close "$tmp/rex-asked" 2>/dev/null || fail "extra terminals" "$got $(lines)"
echo "ok (extra remote terminals: no notes changed and no terminals closed)"

open block:2001-r1 before "$home/web" jcode session_a "" >"$note"
got=$(remember away block:2000-m1 block:2002-m2)
case "$got" in away*) fail "not as many" "it kept a guess: $got $(lines)" ;; esac
[ "$(cat "$note")" = "$(open block:2001-r1 before "$home/web" jcode session_a "")" ] || fail "not as many" "the note changed: $(lines)"
echo "ok (not as many terminals in the sandbox as on your computer: nothing is kept, and it says so)"

rm -f "$tmp/rex-asked"
got=$(remember away --end block:2000-m1 block:2002-m2)
[ "$got" = "away 1" ] && [ "$(cat "$note")" = "$(open away:block:2000-m1 before "$home/web" jcode session_a "")" ] || fail "coming back" "$got $(lines)"
grep -q 'block.close.*block:2001-r1' "$tmp/rex-asked" || fail "coming back" "the sandbox's Rex was not asked to close the terminal of before: $(cat "$tmp/rex-asked" 2>/dev/null)"
grep -q -- '--autostart=false' "$tmp/rex-asked" && ! grep -v -- '--autostart=false' "$tmp/rex-asked" | grep -q . || fail "coming back" "a Rex server could be started by it: $(cat "$tmp/rex-asked")"
echo "ok (as it comes back, what there is comes back in order, and the terminal of before is closed in the sandbox's Rex)"

{
  open away:block:2000-m1 before "$home/web" jcode session_a ""
  open away:block:0500-m0 before "$home/web" jcode session_stale ""
} >"$note"
got=$(remember away --end block:2000-m1)
[ "$got" = "away 1" ] && [ "$(cat "$note")" = "$(open away:block:2000-m1 before "$home/web" jcode session_a "")" ] || fail "kept before" "$got $(lines)"
echo "ok (what was kept as it was put away stays kept as it comes back, and a line that no terminal will take is dropped)"
got=$(remember away)
[ "$got" = "away 0" ] && grep -q '^away:block:2000-m1' "$note" || fail "no terminal" "$got $(lines)"
echo "ok (asked about no terminal, it keeps what it has)"

# Noting a terminal reads /proc, so on Linux only (CI runs both). The names here come after any that Rex gives, so
# that a terminal of yours, should this run in one, is never taken for one of the session's.
if [ -r /proc/self/environ ] && command -v script >/dev/null 2>&1; then
  cat >"$tmp/bin/claude" <<'EOF'
#!/bin/sh
mkdir -p "$HOME/.claude/sessions"
echo '{"sessionId":"abc-1"}' >"$HOME/.claude/sessions/$$.json"
sleep 30
EOF
  rm -f "$note" "$note.since"
  # shellcheck disable=SC2016
  env HOME="$home" PATH="$tmp/bin:$PATH" REX_BLOCK=block:z001-r1 script -qec 'bash -c "(cd $HOME/web; claude --model opus; true); true"' /dev/null >/dev/null 2>&1 </dev/null &
  pid=$!
  sleep 1.5
  got=$(remember away block:z000-m1)
  [ "$got" = "away 1" ] && [ "$(grep z00 "$note")" = "$(open away:block:z000-m1 now "$home/web" claude abc-1 "--model opus")" ] || fail "a terminal that runs" "$got $(lines)"
  echo "ok (a terminal that runs is kept as it is now: the conversation, the folder and the options)"
  # As the session comes back that terminal still runs: the sandbox slept so briefly that its programs went on.
  t0=$(date +%s)
  got=$(remember away --end block:z000-m1)
  wait "$pid" 2>/dev/null || true
  [ "$got" = "away 1" ] && [ $(($(date +%s) - t0)) -lt 15 ] || fail "ended" "$got, and it ran for $(($(date +%s) - t0)) s more"
  [ "$(grep z00 "$note")" = "$(open away:block:z000-m1 now "$home/web" claude abc-1 "--model opus")" ] || fail "ended" "$(lines)"
  echo "ok (as it comes back, a terminal of before that still runs is ended, and its kept line stays)"
fi

# ---- on your computer: the session moves into Done, and comes back (bin/rex-sandbox)

T=$tmp/mac
export T
mkdir -p "$T/t"
# A pretend Rex. Its sessions are in $T/rex.json, in the order of the app's sidebar, and what changes them lands in
# $T/calls. A terminal on a host is refused as "not reached" as often as $T/unreached says, and the method named in
# $T/refuse is refused.
cat >"$T/rex" <<'EOF'
#!/bin/bash
J=$T/rex.json
put() { jq "$@" "$J" >"$J.new" && mv "$J.new" "$J"; }
next() { local n; n=$(($(cat "$T/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$T/n"; echo "$1$n"; }
said() { echo "$*" >>"$T/calls"; }
[ "${1:-}" != --autostart=false ] || shift
case "${1:-} ${2:-}" in
  "window new") echo "      --host HOST   run it on HOST"; exit 0 ;;
  "api describe") echo '{"host": {"type": "string"}}'; exit 0 ;;
  "hosts list") jq -c '{hosts: [.hosts[] | {host: .}]}' "$J"; exit 0 ;;
  "hosts add" | "hosts remove") exit 0 ;;
  "block ls") jq -c --arg b "$4" '{blocks: [.sessions[] | select(any(.blocks[]; .block_id == $b)) | .blocks[]]}' "$J"; exit 0 ;;
  "api call") shift 2 ;;
  kill\ *)
    said "kill $(jq -r --arg s "$2" '.sessions[] | select(.session_id == $s) | .label' "$J")"
    put --arg s "$2" 'del(.sessions[] | select(.session_id == $s))'
    exit 0
    ;;
  *) echo "the pretend rex does not know: $*" >&2; exit 1 ;;
esac
sel=""
[ "${1:-}" != -s ] || { sel=$2; shift 2; }
m=$1 a=${2:-"{}"}
[ -z "$sel" ] || a=$(jq -c --arg b "$sel" --argjson a "$a" '([.sessions[] | select(any(.blocks[]; .block_id == $b)) | .session_id][0]) as $s | $a + {session_id: $s}' "$J")
if [ "$(cat "$T/unreached" 2>/dev/null || echo 0)" -gt 0 ] && printf '%s' "$a" | jq -e '[.. | objects | select(has("host"))] | length > 0' >/dev/null; then
  echo $(($(cat "$T/unreached") - 1)) >"$T/unreached"
  echo 'Error: stream response "control-1" failed: the host has not been reached (status=409 code=conflict)'
  exit 1
fi
[ "$m" != "$(cat "$T/refuse" 2>/dev/null)" ] || { echo "Error: refused"; exit 1; }
# A block as Rex keeps it, from the layout it was asked for, and how the calls name one.
DEFS='def blk($id; $w): {block_id: $id, label: (.label // "shell"), flavor: .flavor, window_id: $w} + (if .host then {host: .host} else {} end)
    + {command: (.options.command // null), env: (.options.env // null)};
  def name: "\(.label // "shell")\(if .host then " on " + .host else "" end)\(if .options.env.REX_SANDBOX_WAS then " for " + .options.env.REX_SANDBOX_WAS else "" end)";
  def unnamed($w): "Window " + ("0000000" + ($w | ltrimstr("w")))[-8:];
  def of($a): .sessions[] | select(.session_id == $a.session_id);'
case "$m" in
  hosts.list) jq -c '{hosts: .hosts}' "$J" ;;
  hosts.remove) echo '{"removed": true}' ;;
  session.list) jq -c '{sessions: [.sessions[] | {session_id: .session_id, label: .label}]}' "$J" ;;
  session.list_blocks) jq -c --argjson a "$a" "$DEFS"'{blocks: [of($a) | .blocks[]]}' "$J" ;;
  session.view) jq -c --argjson a "$a" "$DEFS"'of($a) | {session_id: .session_id, label: .label, active_window_id: .active, windows: .windows}' "$J" ;;
  session.create)
    # Rex takes a tab's name as window_label, and makes nothing of a field it does not know.
    printf '%s' "$a" | jq -e '.initial_windows | length == 1 and (.[0] | keys - ["layout", "window_label"] | length == 0)' >/dev/null || { echo "Error: not a window"; exit 1; }
    s=$(next s) w=$(next w) b=$(next b)
    said "create $(printf '%s' "$a" | jq -r "$DEFS"'"\(.label): \(.initial_windows[0].window_label // "-") \(.initial_windows[0].layout.block | name)"')"
    put --argjson a "$a" --arg s "$s" --arg w "$w" --arg b "$b" "$DEFS"'.sessions += [{session_id: $s, label: $a.label, active: $w,
      windows: [{window_id: $w, label: ($a.initial_windows[0].window_label // unnamed($w))}], blocks: [$a.initial_windows[0].layout.block | blk($b; $w)]}]'
    jq -cn --arg s "$s" --arg w "$w" --arg b "$b" '{session_id: $s, initial_windows: [{window_id: $w, block_ids: [$b]}]}'
    ;;
  session.new_window)
    w=$(next w) b=$(next b)
    said "tab in $(jq -r --argjson a "$a" "$DEFS"'of($a) | .label' "$J"): $(printf '%s' "$a" | jq -r "$DEFS"'"\(.window_label // "-") \(.layout.block | name)"')"
    put --argjson a "$a" --arg w "$w" --arg b "$b" "$DEFS"'(.sessions[] | select(.session_id == $a.session_id)) |= (.windows += [{window_id: $w, label: ($a.window_label // unnamed($w))}]
      | .blocks += [$a.layout.block | blk($b; $w)] | if $a.focus == false then . else .active = $w end)'
    jq -cn --arg w "$w" --arg b "$b" '{window_id: $w, block_ids: [$b], revision: 1}'
    ;;
  session.new_split)
    b=$(next b)
    said "beside $(jq -r --argjson a "$a" "$DEFS"'of($a) | "\(.blocks[] | select(.block_id == $a.anchor_id) | .label) in \(.label)"' "$J"): $(printf '%s' "$a" | jq -r "$DEFS"'.layout.block | name')"
    put --argjson a "$a" --arg b "$b" "$DEFS"'(.sessions[] | select(.session_id == $a.session_id)) |= ((.blocks[] | select(.block_id == $a.anchor_id) | .window_id) as $w
      | .blocks += [$a.layout.block | blk($b; $w)])'
    jq -cn --arg b "$b" '{block_ids: [$b], revision: 1}'
    ;;
  session.set_window_label)
    said "name a tab $(printf '%s' "$a" | jq -r .label)"
    put --argjson a "$a" '(.sessions[] | select(.session_id == $a.session_id) | .windows[] | select(.window_id == $a.window_id) | .label) = $a.label'
    ;;
  session.focus_window)
    said "front $(jq -r --argjson a "$a" "$DEFS"'of($a) | .windows[] | select(.window_id == $a.window_id) | .label' "$J")"
    put --argjson a "$a" '(.sessions[] | select(.session_id == $a.session_id) | .active) = $a.window_id'
    ;;
  session.move)
    said "move $(jq -r --argjson a "$a" "$DEFS"'"\(of($a) | .label) before \([.sessions[] | select(.session_id == $a.before_session_id) | .label][0] // "the end")"' "$J")"
    put --argjson a "$a" '(.sessions | map(select(.session_id == $a.session_id))[0]) as $x | .sessions |= map(select(.session_id != $a.session_id))
      | (if $a.before_session_id then (.sessions | map(.session_id) | index($a.before_session_id)) else null end) as $i
      | if $i == null then .sessions += [$x] else .sessions |= (.[:$i] + [$x] + .[$i:]) end'
    ;;
  block.close)
    said "close $(jq -r --argjson a "$a" "$DEFS"'of($a) | .blocks[] | select(.block_id == $a.block_id) | .label' "$J")"
    put --argjson a "$a" '(.sessions[] | select(.session_id == $a.session_id)) |= (.blocks |= map(select(.block_id != $a.block_id))
      | (.blocks | map(.window_id)) as $in | .windows |= map(select(.window_id as $w | $in | index($w) != null)))'
    ;;
  block.method) ;;
  *) echo "the pretend rex does not know: $m" >&2; exit 1 ;;
esac
EOF
# The rex-sandbox command that the tabs run, and that "away" and "back" start: it notes what it is asked.
cat >"$T/self" <<'EOF'
#!/bin/sh
echo "self $*" >>"$T/calls"
case "$1" in
  refresh) touch "$T/refreshed" ;;
  back) [ ! -f "$T/back-fails" ] || { echo "rex-sandbox: Rex said no" >&2; exit 1; } ;;
esac
EOF
chmod +x "$T/rex" "$T/self"

# as <bash>: runs it in rex-sandbox as it is read, with the pretend Rex and a pretend provider and sandbox. The
# sandbox answers "remember.sh away" with what $T/box-says holds. One from before put away answers nothing until
# it has the scripts of now ($T/old-box).
as() {
  HERE=$here REX_SANDBOX_HOME=$T/state REX_SANDBOX_REX=$T/rex REX_SANDBOX_ICON='⛵' TMPDIR=$T/t bash -c '
    . "$HERE/bin/rex-sandbox" || exit 1
    SELF=$T/self
    sleep() { :; }
    provider_info() { echo "$(cat "$T/provider") 10.0.0.1 22"; }
    provider_states() { echo "bx_1 $(cat "$T/provider")"; echo "bx_2 awake"; }
    provider_stop() { echo stop >>"$T/calls"; [ ! -f "$T/stop-fails" ] || { echo "Boat said no"; return 1; }; echo asleep >"$T/provider"; }
    provider_run() { echo "in the sandbox: ${3#*remember.sh }" >>"$T/calls"; [ ! -f "$T/old-box" ] || [ -f "$T/refreshed" ] || return 0; cat "$T/box-says"; }
    provider_delete() { echo delete >>"$T/calls"; }
    '"$1" "$mark" >"$T/out" 2>"$T/err"
}
calls() { [ -f "$T/calls" ] && tr '\n' ',' <"$T/calls" || true; }
rex_has() { jq -e "$@" "$T/rex.json" >/dev/null; }
# The pretend Rex as each case finds it: a session of yours, and the session of api-fix with two tabs on its
# sandbox. The second is named "logs" and is in front, and its terminal was made first.
fresh() {
  rm -rf "$T/state" "$T/calls" "$T/n" "$T/refreshed" "$T/old-box" "$T/stop-fails" "$T/unreached" "$T/refuse" "$T/back-fails"
  mkdir -p "$T/state/sessions"
  echo '{"name":"api-fix","id":"bx_1"}' >"$T/state/sessions/api-fix.json"
  echo '{"name":"web","id":"bx_2"}' >"$T/state/sessions/web.json"
  echo awake >"$T/provider"
  echo "away 2" >"$T/box-says"
  cat >"$T/rex.json" <<'EOF'
{"hosts": [{"id": "h1", "label": "api-fix", "endpoints": ["ssh://api-fix.rex-sandbox/"]}, {"id": "h2", "label": "web", "endpoints": ["ssh://web.rex-sandbox/"]}],
 "sessions": [
  {"session_id": "mine", "label": "mine", "active": "w0", "windows": [{"window_id": "w0", "label": "Window 00000000"}],
   "blocks": [{"block_id": "m0", "label": "shell", "flavor": "com.superlogical.terminal.shell", "window_id": "w0"}]},
  {"session_id": "sa", "label": "⛵ api-fix", "active": "wb", "windows": [{"window_id": "wa", "label": "Window 0000000a"}, {"window_id": "wb", "label": "logs"}],
   "blocks": [{"block_id": "tb", "label": "shell", "flavor": "com.superlogical.terminal.shell", "host": "h1", "window_id": "wb"},
              {"block_id": "ta", "label": "shell", "flavor": "com.superlogical.terminal.shell", "host": "h1", "window_id": "wa"}]},
  {"session_id": "sw", "label": "⛵ web", "active": "ww", "windows": [{"window_id": "ww", "label": "Window 0000000b"}],
   "blocks": [{"block_id": "tw", "label": "shell", "flavor": "com.superlogical.terminal.shell", "host": "h2", "window_id": "ww"}]}]}
EOF
  echo "ta claude" >"$T/state/sessions/api-fix.sa.programs"
}
noted() { jq -c '{active: .active, tabs: .tabs}' "$T/state/sessions/api-fix.away" 2>/dev/null || true; }
tabs_noted='{"active":1,"tabs":[{"block":"ta","label":"","program":"claude"},{"block":"tb","label":"logs","program":""}]}'

fresh
jq '.sessions[1].blocks += .sessions[0].blocks' "$T/rex.json" >"$T/rex.new" && mv "$T/rex.new" "$T/rex.json"
! as 'cmd_away api-fix' && grep -q 'unrelated tabs' "$T/err" && [ -z "$(calls)" ] || fail "mixed session" "$(calls)"
echo "ok (a session containing another terminal stays open)"

fresh
as 'cmd_away api-fix --json' || fail "away" "$(cat "$T/err")"
[ "$(cat "$T/out")" = '{"name":"api-fix","state":"away","tabs":2,"done_session_id":"s1"}' ] || fail "away" "it answered: $(cat "$T/out")"
[ "$(calls)" = "in the sandbox: away ta tb,create Done: ⛵ api-fix Away api-fix,kill ⛵ api-fix,stop," ] || fail "away" "$(calls)"
echo "ok (put away: what is open is noted in the sandbox, its tab in Done is made, its session is closed and the sandbox stopped, in that order)"
[ "$(noted)" = "$tabs_noted" ] || fail "what is noted" "$(noted)"
echo "ok (its tabs are noted in the order they had, with the name you gave one, the program that was open and the tab in front)"
rex_has '.sessions | map(.label) == ["mine", "⛵ web", "Done"]' || fail "the sessions" "$(jq -c '.sessions | map(.label)' "$T/rex.json")"
rex_has --arg self "$T/self" '.sessions[2].blocks | length == 1 and .[0].command == [$self, "away-note", "api-fix", "claude"] and .[0].env.REX_SANDBOX_HOME != null' ||
  fail "the tab in Done" "$(jq -c '.sessions[2].blocks' "$T/rex.json")"
echo "ok (the tab in Done is the note of that session, under the session's name, and no other session is touched)"
[ ! -e "$T/state/sessions/api-fix.sa.programs" ] && [ "$(cat "$T/provider")" = asleep ] || fail "after it" "what was noted of its closed session is still there"
as 'cmd_list --json' && jq -e 'map(select(.name == "api-fix"))[0] | .away == true and .state == "asleep"' "$T/out" >/dev/null || fail "list" "$(cat "$T/out")"
as 'cmd_list' && grep -q '^api-fix  *away ' "$T/out" && grep -q '^web  *awake ' "$T/out" || fail "list" "$(cat "$T/out")"
echo "ok (list says which are put away)"

# The second one goes into the same Done.
rm -f "$T/calls"
echo awake >"$T/provider"
echo "away 1" >"$T/box-says"
as 'cmd_away web' || fail "a second one" "$(cat "$T/err")"
[ "$(calls)" = "in the sandbox: away tw,tab in Done: ⛵ web Away web,kill ⛵ web,stop," ] || fail "a second one" "$(calls)"
rex_has '.sessions | map(.label) == ["mine", "Done"]' && rex_has '.sessions[1].windows | map(.label) == ["⛵ api-fix", "⛵ web"]' || fail "a second one" "$(jq -c '.sessions' "$T/rex.json")"
grep -q 'web is put away, in Done' "$T/out" || fail "a second one" "$(cat "$T/out")"
echo "ok (a second session goes into the same Done, as a tab after the first)"

# Asleep: each terminal is out of its tab, and a note has its place (bin/rex-sandbox-tabs.lua).
fresh
echo asleep >"$T/provider"
jq '(.sessions[] | select(.session_id == "sa")) |= (.label = "⛵ api-fix 💤" | .blocks = [(.blocks[] | del(.window_id) + {availability: {state: "unavailable"}}),
  {block_id: "nb", label: "Asleep api-fix", flavor: "com.superlogical.terminal.shell", window_id: "wb"},
  {block_id: "na", label: "Asleep api-fix", flavor: "com.superlogical.terminal.shell", window_id: "wa"}])' "$T/rex.json" >"$T/rex.new" && mv "$T/rex.new" "$T/rex.json"
printf 'tb nb\nta na\n' >"$T/state/sessions/api-fix.sa.asleep"
as 'cmd_away api-fix' || fail "asleep" "$(cat "$T/err")"
[ "$(calls)" = "create Done: ⛵ api-fix Away api-fix,kill ⛵ api-fix 💤," ] || fail "asleep" "$(calls)"
[ "$(noted)" = "$tabs_noted" ] || fail "asleep" "$(noted)"
[ ! -e "$T/state/sessions/api-fix.sa.asleep" ] || fail "asleep" "what was noted of its closed session is still there"
echo "ok (one that sleeps is put away without waking it: its tabs are known by the notes that have their places)"

# What can go wrong, and what is left then.
fresh
echo session.create >"$T/refuse"
! as 'cmd_away api-fix' || fail "no tab in Done" "it went on"
grep -q 'api-fix was not put away' "$T/err" && [ ! -e "$T/state/sessions/api-fix.away" ] && rex_has '.sessions | map(.label) == ["mine", "⛵ api-fix", "⛵ web"]' &&
  [ "$(calls)" = "in the sandbox: away ta tb," ] || fail "no tab in Done" "$(cat "$T/err") $(calls)"
echo "ok (Rex does not make the tab in Done: nothing is closed and nothing is stopped)"
fresh
echo "not as many here as there: 1 and 2" >"$T/box-says"
! as 'cmd_away api-fix' || fail "not noted" "it went on"
grep -q 'could not be noted (not as many here as there: 1 and 2)' "$T/err" && [ ! -e "$T/state/sessions/api-fix.away" ] && [ "$(calls)" = "in the sandbox: away ta tb," ] ||
  fail "not noted" "$(cat "$T/err") $(calls)"
echo "ok (the sandbox could not note what is open: nothing is put away, and it says why)"
fresh
touch "$T/old-box"
as 'cmd_away api-fix' || fail "an older sandbox" "$(cat "$T/err")"
[ "$(calls)" = "in the sandbox: away ta tb,self refresh api-fix,in the sandbox: away ta tb,create Done: ⛵ api-fix Away api-fix,kill ⛵ api-fix,stop," ] || fail "an older sandbox" "$(calls)"
echo "ok (a sandbox from before this gets the scripts of now first)"
fresh
touch "$T/stop-fails"
! as 'cmd_away api-fix' || fail "a stop that fails" "it said nothing"
grep -q 'api-fix is in Done now, but its sandbox did not stop (Boat said no)' "$T/err" && [ -e "$T/state/sessions/api-fix.away" ] || fail "a stop that fails" "$(cat "$T/err")"
echo "ok (the sandbox does not stop: it is in Done, and it says that it still runs)"
fresh
as 'cmd_away --session sa --json' && [ "$(noted)" = "$tabs_noted" ] || fail "the session in front" "$(cat "$T/err")"
fresh
! as 'cmd_away --session mine' && grep -q "not a sandbox's" "$T/err" && [ -z "$(calls)" ] || fail "a session of yours" "$(cat "$T/err") $(calls)"
echo "ok (the session in front is put away when it is a sandbox's, and one of yours is not)"
fresh
! as 'TABS=sandbox; cmd_away api-fix' && grep -q 'needs Rex 1.1' "$T/err" && [ -z "$(calls)" ] || fail "an older Rex" "$(cat "$T/err") $(calls)"
echo "ok (with a Rex that has no tabs on other hosts there is nothing to put away)"

# It comes back: at once as a row of its own, with a tab that wakes the sandbox.
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
rm -f "$T/calls"
as 'cmd_back api-fix --json' || fail "back" "$(cat "$T/err")"
[ "$(cat "$T/out")" = '{"name":"api-fix","away":true,"session_id":"s4"}' ] || fail "back" "it answered: $(cat "$T/out")"
[ "$(calls)" = "create ⛵ api-fix: - Waking api-fix,move ⛵ api-fix before Done,self tabs --start," ] || fail "back" "$(calls)"
rex_has --arg self "$T/self" --argjson now "$(date +%s)" '.sessions | map(.label) == ["mine", "⛵ web", "⛵ api-fix", "Done"] and (.[2].blocks[0] | .command == [$self, "asleep", "api-fix", "claude"]
  and ((.env.REX_SANDBOX_TAB_GO | tonumber) - $now | fabs) < 30)' ||
  fail "back" "$(jq -c '.sessions[2]' "$T/rex.json")"
echo "ok (back: its own session again, before Done, with a tab that wakes the sandbox at once)"
rm -f "$T/calls"
as 'cmd_back api-fix --json' && [ "$(cat "$T/out")" = '{"name":"api-fix","away":true,"session_id":"s4"}' ] && [ "$(calls)" = "self tabs --start," ] || fail "back, twice" "$(cat "$T/out") $(calls)"
as 'cmd_back web --json' && [ "$(cat "$T/out")" = '{"name":"web","away":false}' ] || fail "back, not away" "$(cat "$T/out")"
echo "ok (asked twice it is the same session, and one that is not put away is left to wake)"
rm -f "$T/calls"
! as 'TABS=sandbox; cmd_back api-fix' && grep -q 'needs Rex 1.1' "$T/err" && [ -z "$(calls)" ] || fail "back, an older Rex" "$(cat "$T/err") $(calls)"
echo "ok (with a Rex that has no tabs on other hosts it is not brought back halfway)"

# That tab wakes the sandbox at once, and asks for nothing.
rm -f "$T/calls"
as 'export REX_SANDBOX_TAB_GO=$(date +%s) REX_BLOCK=b6; cmd_asleep api-fix' </dev/null || fail "the tab that wakes it" "$(cat "$T/err")"
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/calls" ] && break; command sleep 0.2; done
[ "$(calls)" = "self wake api-fix --into-tab," ] || fail "the tab that wakes it" "$(calls)"
echo "ok (the tab that wakes it does so at once, with no key)"
# Rex starts a tab's command again when its server starts again: by then it only says that the sandbox sleeps.
rm -f "$T/calls"
as 'export REX_SANDBOX_TAB_GO=$(($(date +%s) - 3600)) REX_BLOCK=b6; cmd_asleep api-fix' </dev/null || fail "that tab, later" "$(cat "$T/err")"
command sleep 0.5
[ -z "$(calls)" ] && grep -q 'api-fix is asleep' "$T/out" || fail "that tab, later" "$(calls) $(cat "$T/out")"
echo "ok (started again an hour later, as when Rex starts again, it wakes nothing by itself)"

# The wake of that tab ($REX_BLOCK), once the sandbox is awake: Rex has not reached it yet, twice.
rm -f "$T/calls"
echo 2 >"$T/unreached"
as 'REX_BLOCK=b6; rex_back api-fix h1 here' || fail "its tabs" "$(cat "$T/err")"
[ "$(cat "$T/out")" = s4 ] || fail "its tabs" "it answered: $(cat "$T/out")"
want="in the sandbox: away --end ta tb,beside Waking api-fix in ⛵ api-fix: shell on h1 for ta,tab in ⛵ api-fix: logs shell on h1 for tb,front logs,move ⛵ api-fix before Done,close Away api-fix,kill Done,"
[ "$(calls)" = "$want" ] || fail "its tabs" "$(calls)"
[ ! -e "$T/state/sessions/api-fix.away" ] && [ ! -e "$T/state/sessions/api-fix.away.lock" ] || fail "its tabs" "it is still noted as put away"
echo "ok (its tabs come back in their order, each told which one it stands for, the first in the place of the tab that woke it)"
echo "ok (the tab that was in front is in front, its name is back, and Done is closed with its last tab)"

# From the command line there is no such tab: wake makes the session.
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
rm -f "$T/calls"
as 'rex_back api-fix h1' || fail "wake" "$(cat "$T/err")"
want="in the sandbox: away --end ta tb,create ⛵ api-fix: - shell on h1 for ta,tab in ⛵ api-fix: logs shell on h1 for tb,front logs,move ⛵ api-fix before Done,close Away api-fix,kill Done,"
[ "$(cat "$T/out")" = s4 ] && [ "$(calls)" = "$want" ] || fail "wake" "$(cat "$T/out") $(calls)"
echo "ok (wake from the command line makes the session, with the same tabs)"

fresh
! as 'ICON= DONE=api-fix cmd_away api-fix' && grep -q 'different DONE' "$T/err" && [ -z "$(calls)" ] || fail "name collision" "$(calls)"
echo "ok (the folder cannot be the sandbox itself)"
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
echo session.new_window >"$T/refuse"
! as 'rex_back api-fix h1' && jq -e '.restored == 1' "$T/state/sessions/api-fix.away" >/dev/null || fail "partial restore" "$(calls)"
rm -f "$T/refuse" "$T/calls"
as 'cmd_back api-fix --json' || fail "resume restore" "$(cat "$T/err")"
for _ in 1 2 3 4 5 6 7 8 9 10; do grep -q 'self wake api-fix' "$T/calls" 2>/dev/null && break; command sleep 0.2; done
grep -q 'self wake api-fix' "$T/calls" && [ -f "$T/state/sessions/api-fix.away" ] || fail "resume restore" "$(calls)"
as 'rex_back api-fix h1' && [ ! -f "$T/state/sessions/api-fix.away" ] && rex_has '[.sessions[] | select(.label == "⛵ api-fix") | .blocks | length] == [2]' || fail "resume restore" "$(calls) $(cat "$T/err")"
echo "ok (a refused second tab stays noted, and the next try opens it without a second of the first)"
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
echo session.new_window >"$T/refuse"
! as 'rex_back api-fix h1' || fail "partial, then closed" "$(calls)"
rm -f "$T/refuse"
jq 'del(.sessions[] | select(.label == "⛵ api-fix"))' "$T/rex.json" >"$T/rex.new" && mv "$T/rex.new" "$T/rex.json"
as 'rex_back api-fix h1' && rex_has '[.sessions[] | select(.label == "⛵ api-fix") | .blocks | length] == [2]' || fail "partial, then closed" "$(calls) $(cat "$T/err")"
echo "ok (closed when only some of its tabs were back, it comes back with all of them)"

# Two opens at once: one session. A few times, for what goes wrong here does so rarely.
for _ in 1 2 3 4 5; do
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
rm -f "$T/calls"
as 'sleep() { command sleep "$@"; }; (cmd_back api-fix --json) >"$T/one" & (cmd_back api-fix --json) >"$T/two" & wait' || fail "two opens" "$(cat "$T/err")"
[ -s "$T/one" ] && cmp -s "$T/one" "$T/two" && rex_has '[.sessions[] | select(.label == "⛵ api-fix")] | length == 1' && [ ! -e "$T/state/sessions/api-fix.away.open" ] ||
  fail "two opens" "$(cat "$T/one" "$T/two" "$T/err") $(calls)"
done
echo "ok (opened twice at once, it is one session)"

# Two wakes at once: one brings it back.
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
rm -f "$T/calls"
mkdir "$T/state/sessions/api-fix.away.lock"
as 'rex_back api-fix h1; echo "answered $?"' && grep -qx 'answered 2' "$T/out" && [ -z "$(calls)" ] || fail "two at once" "$(cat "$T/out") $(calls)"
touch -t 202001010000 "$T/state/sessions/api-fix.away.lock"
as 'rex_back api-fix h1' && [ ! -e "$T/state/sessions/api-fix.away" ] || fail "a lock that was left" "$(cat "$T/err")"
echo "ok (a second wake beside the first opens nothing of its own, and a lock that was left is not for ever)"

# The first tab does not open: it stays put away, for the next try.
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
echo session.create >"$T/refuse"
! as 'rex_back api-fix h1' && [ -e "$T/state/sessions/api-fix.away" ] && [ ! -e "$T/state/sessions/api-fix.away.lock" ] && rex_has '.sessions | map(.label) == ["mine", "⛵ web", "Done"]' ||
  fail "tabs that do not open" "$(cat "$T/err")"
echo "ok (its tabs do not open: it stays put away, and the next wake tries again)"

# Deleted while it is put away.
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
rm -f "$T/calls"
as 'ONECLI=true; cmd_delete api-fix --yes' || fail "delete" "$(cat "$T/err")"
[ "$(calls)" = "delete,close Away api-fix,kill Done," ] || fail "delete" "$(calls)"
for f in "$T/state/sessions"/api-fix*; do [ ! -e "$f" ] || fail "delete" "$f is left"; done
echo "ok (deleted while put away: its tab in Done goes, and Done with it)"

# The note in Done.
fresh
as 'cmd_away api-fix' || fail "away" "$(cat "$T/err")"
rm -f "$T/calls"
as 'cmd_away_note api-fix' </dev/null || fail "the note" "$(cat "$T/err")"
grep -q 'api-fix is put away' "$T/out" && grep -q 'with 2 tabs' "$T/out" && [ -z "$(calls)" ] || fail "the note" "$(cat "$T/out") $(calls)"
echo "ok (the note says that it is put away, and brings nothing back by itself)"
printf 'typed too much\n' | as 'cmd_away_note api-fix' || fail "Enter" "$(cat "$T/err")"
[ "$(calls)" = "self back api-fix," ] && grep -q 'It is coming back as a row of its own: ⛵ api-fix' "$T/out" || fail "Enter" "$(calls) $(cat "$T/out")"
echo "ok (Enter brings it back, and the note says where it is)"
touch "$T/back-fails"
printf '\n' | as 'cmd_away_note api-fix' || fail "a try that fails" "$(cat "$T/err")"
grep -q 'Rex said no' "$T/out" || fail "a try that fails" "$(cat "$T/out")"
echo "ok (a try that fails is said, and the note stays)"
rm -f "$T/state/sessions/api-fix.away" "$T/calls"
printf '\n' | as 'cmd_away_note api-fix' || fail "no longer put away" "$(cat "$T/err")"
grep -q 'api-fix is not put away any more' "$T/out" && [ -z "$(calls)" ] || fail "no longer put away" "$(cat "$T/out") $(calls)"
echo "ok (brought back by another way: the note says so, and Enter closes it)"

[ "$(ps -Aeo args | grep -F "$mark" | grep -vc grep || true)" = 0 ] || fail "nothing is left running" "$(ps -Aeo pid,args | grep -F "$mark" | grep -v grep | cut -c1-90)"
[ -z "$(ls "$T/t")" ] || fail "no file is left" "$(ls "$T/t")"
echo "ok (nothing is left running, and no file is left)"
