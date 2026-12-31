#!/bin/sh
# The stages in the sidebar (bin/stages.sh), with a pretend Rex, GitHub and sandbox. The rules are in test/stages.sh.
#
#   sh test/sidebar.sh
here=$(cd "$(dirname "$0")/.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is missing"; exit 1; }
fail() { printf 'FAIL (%s)\n  got  %s\n  want %s\n' "$1" "$2" "$3"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/rex-sandbox-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
export T
mkdir -p "$T/bin" "$T/state/sessions" "$T/t"
cat >"$T/bin/rex" <<'EOF'
#!/bin/bash
# Its sessions are in $T/rex.json, in the order of the sidebar. What changes them lands in $T/calls.
J=$T/rex.json
put() { jq "$@" "$J" >"$J.new" && mv "$J.new" "$J"; }
next() { local n; n=$(($(cat "$T/n" 2>/dev/null || echo 0) + 1)); echo "$n" >"$T/n"; echo "$1$n"; }
said() { echo "$*" >>"$T/calls"; }
[ "$1" != --autostart=false ] || shift
case "$1 $2" in
  "window new") echo "--host HOST"; exit 0 ;;
  "whoami --json") echo '{"endpoint": "unix:///one"}'; exit 0 ;;
  "api describe") echo '{"host": 1}'; exit 0 ;;
  "api call") shift 2 ;;
  "--timeout 4s") shift 5; said "go $*"; [ ! -f "$T/go-says" ] || { cat "$T/go-says"; exit 1; }; exit 0 ;;
  "open "*) said "open $2"; exit 0 ;;
  *) echo "the pretend rex does not know: $*" >&2; exit 1 ;;
esac
m=$1 a=${2:-"{}"}
[ "$m" != "$(cat "$T/refuse" 2>/dev/null)" ] || { echo "Error: refused"; exit 1; }
of='def of($a): .sessions[] | select(.session_id == $a.session_id);'
case "$m" in
  session.list) jq -c '{sessions: [.sessions[] | {session_id: .session_id, "label": .label}]}' "$J" ;;
  session.view) jq -c --argjson a "$a" "$of"'of($a) | {windows: .windows}' "$J" ;;
  session.list_blocks) jq -c --argjson a "$a" "$of"'of($a) | {blocks: .blocks}' "$J" ;;
  block.method) jq -c --argjson a "$a" '.status[$a.block_id] // {records: []}' "$J" ;;
  session.create)
    s=$(next s)
    said "create $(printf '%s' "$a" | jq -r .label)"
    put --argjson a "$a" --arg s "$s" '.sessions += [{session_id: $s, "label": $a.label, windows: [], blocks: []}]'
    jq -cn --arg s "$s" '{session_id: $s}'
    ;;
  session.new_window)
    w=$(next w)
    said "tab $(printf '%s' "$a" | jq -r '.window_label + ": " + (.layout.block.options.command[1:] | join(" "))')"
    put --argjson a "$a" --arg w "$w" '(.sessions[] | select(.session_id == $a.session_id)) |= (.windows += [{window_id: $w, "label": $a.window_label}] | .blocks += [{block_id: "b\($w)", window_id: $w, owner: "client:1", "label": $a.layout.block.label}])'
    jq -cn --arg w "$w" '{window_id: $w, block_ids: ["b" + $w]}'
    ;;
  session.move_window)
    put --argjson a "$a" '(.sessions[] | select(.session_id == $a.session_id) | .windows) |= ((map(select(.window_id == $a.window_id))) as $x | $x + map(select(.window_id != $a.window_id)))'
    ;;
  block.close)
    said "close block"
    put --argjson a "$a" '(.sessions[] | select(.session_id == $a.session_id)) |= ((.blocks[] | select(.block_id == $a.block_id) | .window_id) as $w | .blocks |= map(select(.block_id != $a.block_id)) | .windows |= map(select(.window_id != $w)))'
    ;;
  session.set_window_label)
    said "name $(printf '%s' "$a" | jq -r .label)"
    put --argjson a "$a" '(.sessions[] | select(.session_id == $a.session_id) | .windows[] | select(.window_id == $a.window_id) | .label) = $a.label'
    ;;
  session.move)
    said move
    put --argjson a "$a" '(.sessions | map(select(.session_id == $a.session_id))) as $x | .sessions |= map(select(.session_id != $a.session_id)) + $x'
    ;;
  session.destroy)
    said "close $(jq -r --argjson a "$a" "$of"'of($a) | .label' "$J")"
    put --argjson a "$a" 'del(.sessions[] | select(.session_id == $a.session_id))'
    ;;
  *) echo "the pretend rex does not know: $m" >&2; exit 1 ;;
esac
EOF
cat >"$T/bin/ssh" <<'EOF'
#!/bin/bash
# The sandbox: its agents.sh answers $T/<name>.seen, and what is written to a terminal lands in $T/calls.
for a in "$@"; do case "$a" in *.rex-sandbox) name=${a%.rex-sandbox} ;; esac; done
[ -f "$T/$name.seen" ] || { echo "$name was reached" >>"$T/woken"; exit 1; }
last=${!#}
case "$last" in
  "bash -s") cat >/dev/null; cat "$T/$name.seen" ;;
  *) echo "tell $name $(printf '%s' "$last" | sed -E 's/.*state=([a-z]+).*(pts\/[0-9]+).*/\2 \1/')" >>"$T/calls" ;;
esac
EOF
cat >"$T/bin/gh" <<'EOF'
#!/bin/bash
[ ! -f "$T/no-github" ] || exit 1
[ "$1 $2" != "pr view" ] || { cat "$T/pr-$3" 2>/dev/null; exit; }
case "$1" in api) echo me ;; *) cat "$T/prs" ;; esac
EOF
cat >"$T/self" <<'EOF'
#!/bin/sh
case "$1" in list) cat "$T/list" ;; esac
EOF
chmod +x "$T/bin/rex" "$T/bin/ssh" "$T/bin/gh" "$T/self"

# as <bash>: runs it in rex-sandbox as it is read, with the pretend commands before the real ones.
as() {
  env HERE="$here" "PATH=$T/bin:$PATH" REX_SANDBOX_HOME="$T/state" REX_SANDBOX_REX="$T/bin/rex" REX_SANDBOX_ICON='⛵' "TMPDIR=$T/t" bash -c '
    . "$HERE/bin/rex-sandbox" || exit 1
    . "$HERE/bin/stages.sh" || exit 1
    SELF=$T/self
    # (As functions, because rex-sandbox looks in folders of its own before those of PATH.)
    gh() { "$T/bin/gh" "$@"; }
    ssh() { "$T/bin/ssh" "$@"; }
    '"$1" >"$T/out" 2>"$T/err"
}
calls() { [ ! -f "$T/calls" ] || tr '\n' ',' <"$T/calls"; rm -f "$T/calls"; }
side() { jq -r '[.sessions[] | .label + (if .windows == [] then "" else " [" + ([.windows[].label] | join("; ")) + "]" end)] | join(" / ")' "$T/rex.json"; }
sees() { got=$(side); [ "$got" = "$2" ] || fail "$1" "$got $(cat "$T/err")" "$2"; }
has() { got=$(side); case "$got" in *"$2"*) ;; *) fail "$1" "$got $(cat "$T/err")" "$2" ;; esac; }
change() { jq "$1" "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"; }
jcode() { # <name> <busy> <last words>: what the sandbox says of its one agent
  jq -cn --argjson busy "$2" --arg l "$3" '{terms: [{block: "block:000000001fff-9", tty: "pts/0", dir: "/h", kind: "jcode", sid: "s"}],
    agents: [{id: "s", busy: $busy, last: $l, parent: null}], repos: [["o/r", "work", "/h"], ["o/r", "main", "/m"]]}' >"$T/$1.seen"
}
cat >"$T/rex.json" <<'EOF'
{"status": {}, "sessions": [
  {"session_id": "mine", "label": "mine", "windows": [{"window_id": "w0", "label": "Window 00000000"}], "blocks": [{"block_id": "m", "window_id": "w0"}]},
  {"session_id": "sa", "label": "⛵ api", "windows": [{"window_id": "wa", "label": "Window 0000000a"}], "blocks": [{"block_id": "block:000000001000-1", "window_id": "wa", "host": "h1"}]},
  {"session_id": "sb", "label": "⛵ web", "windows": [{"window_id": "wb", "label": "Window 0000000b"}], "blocks": [{"block_id": "block:000000001000-2", "window_id": "wb", "host": "h2"}]},
  {"session_id": "sz", "label": "⛵ old 💤", "windows": [{"window_id": "wz", "label": "Window 0000000c"}], "blocks": [{"block_id": "note", "window_id": "wz"}]}]}
EOF
echo '[{"name": "api", "state": "awake"}, {"name": "web", "state": "awake"}, {"name": "old", "state": "asleep"}]' >"$T/list"
echo '[]' >"$T/prs"
jcode api true ""
jcode web false "Which one?"
as 'echo "$ST"'
D=$(cat "$T/out")
case "$D" in "$T/state/stages/"[0-9]*) ;; *) fail "a folder for this Rex server" "$D $(cat "$T/err")" "$T/state/stages/<number>" ;; esac

# Rex refuses to name a tab, once.
echo session.set_window_label >"$T/refuse"
as 'cmd_stages on' || fail on "$(cat "$T/err")" "exit 0"
has "a refused name" '⛵ web [Window 0000000b]'
rm -f "$T/refuse"
calls >/dev/null
as 'cmd_stages off'
as 'cmd_stages on' || fail on "$(cat "$T/err")" "exit 0"
as 'cmd_stages off'
echo session.set_window_label >"$T/refuse"
as 'cmd_stages on'
rm -f "$T/refuse"
as 'cmd_stages --round'
has "a refused name" '⛵ web [❓ Which one?]'
echo "ok (a name that Rex refused once is given a round later)"
as 'cmd_stages off'
calls >/dev/null

as 'cmd_stages on' || fail on "$(cat "$T/err")" "exit 0"
sees "on" 'mine [Window 00000000] / Sandboxes [Board] / 🟠 NEEDS YOU / ⛵ web [❓ Which one?] / 🔵 WORKING / ⛵ api [⏳ at work] / ⚫ NOT KNOWN / ⛵ old 💤 [not looked at yet (asleep)]'
got=$(calls)
case "$got" in *"tab Board: stages --board,"*"tell api pts/0 working,"*) ;; *) fail "on" "$got" "the board, and jcode's state told to Rex" ;; esac
echo "ok (on: a heading for each stage, what needs you first, and your own session above, untouched)"
as 'cmd_stages --round' || fail "a round" "$(cat "$T/err")" "exit 0"
got=$(calls)
[ -z "$got" ] || fail "nothing changed" "$got" "no call"
echo "ok (a round in which nothing changed changes nothing, and writes nothing to a terminal)"

jcode api false "Done."
as 'cmd_stages --round'
sees "it finished" 'mine [Window 00000000] / Sandboxes [Board] / 🟠 NEEDS YOU / ⛵ web [❓ Which one?] / ⛵ api [👀 finished, have a look] / ⚫ NOT KNOWN / ⛵ old 💤 [not looked at yet (asleep)]'
echo "ok (its agent finished: it moves, its tab says so, and the empty heading goes)"

change '(.sessions[] | select(.session_id == "sa") | .windows[0].label) = "my name"'
jcode api true ""
as 'cmd_stages --round'
has "your name" '🔵 WORKING / ⛵ api [my name]'
echo "ok (a tab that you named keeps your name, and its sandbox still moves)"

echo '[{"number": 5, "url": "https://github.com/o/r/pull/5", "state": "OPEN", "isDraft": false, "statusCheckRollup": [{"conclusion": "SUCCESS"}], "commits": [{"oid": "c1", "authors": [{"login": "guy"}]}]}]' >"$T/prs"
jcode web false "All done."
as 'cmd_stages --round'
has "a pull request" '⛵ web [✅ #5 ready (guy pushed)]'
touch "$T/no-github"
as 'cmd_stages --round'
has "GitHub does not answer" '⛵ web [✅ #5 ready (guy pushed)]'
echo "ok (a pull request and who pushed to it, which stay when GitHub does not answer)"

rm -f "$T/no-github"
echo '{"number": 20, "url": "https://github.com/o/r/pull/20", "state": "OPEN", "isDraft": false, "mergeable": "CONFLICTING", "statusCheckRollup": [{"conclusion": "SUCCESS"}], "commits": [{"oid": "d1", "authors": [{"login": "dependabot[bot]"}]}]}' >"$T/pr-20"
as 'stage_pulls pr-20-x me "$(cat "$T/web.seen")" | tee "$ST/pr-20-x.prs"; touch "$T/no-github"; stage_pulls pr-20-x me "$(cat "$T/web.seen")"'
rm -f "$T/no-github"
[ "$(jq -r 'map("\(.number) \(.conflict)") | join(",")' "$T/out" | tr '\n' '/')" = "20 true,5 null/20 true,5 null/" ] || fail "the pull request a sandbox is named after" "$(cat "$T/out" "$T/err")" "20 and 5, twice"
touch "$T/no-github"
as 'jq -c "map(.of[1] = \"work-20\")" "$ST/pr-20-x.prs" >"$T/x" && mv "$T/x" "$ST/pr-20-x.prs"; stage_pulls pr-20-x me "{\"repos\": [[\"o/r\", \"main\", \"/m\"]]}"'
rm -f "$T/no-github"
[ "$(jq -r 'map(.number) | join(",")' "$T/out")" = 20 ] || fail "found by a branch before, and GitHub does not answer" "$(cat "$T/out" "$T/err")" 20
as 'rm -f "$ST/pr-20-x.prs"'
echo "ok (the pull request a sandbox is named after, also when GitHub does not answer)"
as 'cmd_sent 7'
case "$(cat "$T/err")" in *"no open pull request 7"*) ;; *) fail "sent, one that is not there" "$(cat "$T/err")" "no open pull request 7" ;; esac
as 'cmd_sent "#5"' || fail "sent" "$(cat "$T/err")" "exit 0"
has "you sent it to review" '⚪ WAITING / ⛵ web [🕐 #5 sent to review (guy pushed)]'
as 'cmd_sent https://github.com/o/r/pull/5 --undo'
has "that was a mistake" '⛵ web [✅ #5 ready (guy pushed)]'
as 'cmd_sent 5'
sed 's/"c1"/"c2"/' "$T/prs" >"$T/x" && mv "$T/x" "$T/prs"
as 'cmd_stages --round'
has "a push after it was sent" '⛵ web [✅ #5 ready (guy pushed)]'
echo "ok (sent to review: it waits at once, and an undo or a push takes it back)"
as 'cmd_sent 5'
cp "$T/prs" "$T/green"
sed 's/SUCCESS/FAILURE/' "$T/green" >"$T/prs"
as 'cmd_stages --round'
cp "$T/green" "$T/prs"
as 'cmd_stages --round'
as 'cmd_sent 5'
as 'jq -c "map(.ci = \"red\")" "$ST/web.prs" >"$ST/deleted.prs"; cmd_stages --round; rm -f "$ST/deleted.prs"'
has "what a deleted sandbox last knew ends no note" '⛵ web [🕐 #5 sent to review (guy pushed)]'
as 'cmd_sent 5 --undo'
has "sent, then CI failed, and passed on the same commit" '⛵ web [✅ #5 ready (guy pushed)]'
echo "ok (a note that CI ended does not come back)"
as 'echo {} >"$ST/sent.json"; : >"$ST/lock"; (sleep 3; echo "{\"u\":{\"head\":\"x\"}}" >"$ST/sent.json"; rm -f "$ST/lock") & cmd_sent 5; wait; jq -r "keys | join(\" \")" "$ST/sent.json"'
case "$(tail -1 "$T/out")" in *"pull/5 u") echo "ok (a note waits for who has the notes now, and loses none of theirs)" ;; *) fail "two at the notes" "$(cat "$T/out" "$T/err")" "both" ;; esac
as 'cmd_sent 5 --undo'

change '(.sessions[] | select(.label == "Sandboxes")) |= (.windows = [] | .blocks = [])'
as 'cmd_stages --round'
has "the board's tab was closed" 'Sandboxes [Board]'
change 'del(.sessions[] | select(.label == "Sandboxes" or .label == "🟠 NEEDS YOU"))'
as 'cmd_stages --round'
has "the board and a heading were closed" 'mine [Window 00000000] / Sandboxes [Board] / 🟠 NEEDS YOU / '
echo "ok (the board or a heading that was closed is back a round later)"
# The manager is in the same session (manager.sh): the board's tab comes back beside it, as the first.
change '(.sessions[] | select(.label == "Sandboxes")) |= (.windows = [{window_id: "wm", "label": "Manager"}] | .blocks = [{block_id: "agent", window_id: "wm", "label": "Manager"}])'
as 'cmd_stages --round'
has "the board beside the manager" 'Sandboxes [Board; Manager]'
echo "ok (closed beside the manager, the board is back as the first tab)"

# The board's last line, by the time of the files.
fresh() { as "ST=\$T/f; mkdir -p \"\$ST\"; echo '[]' >\"\$ST/board.json\"; : >\"\$ST/began\"; $1; now=\$(date +%s); stage_fresh \$((now + $2))"; got=$(sed -E 's/[0-9]+s/Ns/g' "$T/out"); [ "$got" = "$3" ] || fail "how old the board is" "$got $(cat "$T/err")" "$3"; }
fresh : 5 'Updated Ns ago · next in Ns'
fresh : 40 'Updated Ns ago · next is due'
fresh ': >"$ST/lock"' 5 'Updated Ns ago · checking now'
fresh 'rm -f "$ST/lock"' 200 '⚠️  Not updated for 3 min, this may be out of date'
echo "ok (the board says how old it is, when it is looked at next, and when no round came for long)"

jcode web false "Is this new?"
: >"$D/lock"
as 'cmd_stages --round'
has "two rounds at once" '⛵ web [✅ #5 ready (guy pushed)]'
touch -t 202001010000 "$D/lock"
as 'cmd_stages --round'
has "a round that was killed" '⛵ web [❓ Is this new?]'
[ ! -e "$D/lock" ] || fail "the lock" "still there" "given back"
echo "ok (one round at a time, and one that was killed does not stop them for good)"

# What a jump to a tab has to say.
jump() {
  echo "$1" >"$T/go-says"
  as 'stage_go sb wb; cat "$ST/said" 2>/dev/null || echo nothing; rm -f "$ST/said"'
  got=$(cat "$T/out")
  case "$got" in "$2"*) ;; *) fail "a jump, $1" "$got $(cat "$T/err")" "$2" ;; esac
}
jump 'Error: Rex.app is not accepting actions. Turn on Remote Control in its Settings.' 'Turn on Remote Control'
jump 'Error: "Mac" did not answer within 4s; the action may still run.' nothing
jump 'Error: no such session' 'Rex did not open the tab: Error: no such session'
rm -f "$T/go-says" "$T/calls"
echo "ok (a jump: only a refusal is called one, and a slow answer is not)"

# The board itself, in a terminal of its own, with nobody at the keys.
if command -v python3 >/dev/null 2>&1; then
  jcode web false "All done."
  as 'cmd_stages --round'
  python3 "$here/test/board.py" "$here" || fail "the board in a terminal" "see above" "both widths, and clicks that arrive"
  echo "ok (the board, wide and on a phone: no line too wide, a click on a name or a pull request arrives, and it ends with its terminal)"
fi

change '(.sessions[] | select(.label == "🔵 WORKING")) |= (.windows = [{window_id: "wx", "label": "yours"}] | .blocks = [{block_id: "bx", window_id: "wx"}])'
calls >/dev/null
as 'cmd_stages off' || fail off "$(cat "$T/err")" "exit 0"
sees "off" 'mine [Window 00000000] / ⛵ api [my name] / ⛵ web [Window 0000000b] / ⛵ old 💤 [Window 0000000c] / Sandboxes [Manager] / 🔵 WORKING [yours]'
got=$(calls)
case "$got" in *"tell api pts/0 clear,"*) ;; *) fail "off" "$got" "what was told to Rex is taken back" ;; esac
echo "ok (off: the order and the names are back. Yours stays, and so do the manager and a heading in which you opened a tab)"
as 'cmd_stages --round'
got=$(calls)
[ -z "$got" ] || fail "a round when off" "$got" "no call"
[ ! -e "$T/woken" ] || fail "asleep" "$(cat "$T/woken")" "never reached"
echo "ok (off is off, and the sandbox that sleeps was never reached)"

# Turned off while a round looks: that round changes nothing any more. And off waits for one that is under way.
as 'cmd_stages on'
as 'cmd_stages off'
before=$(side)
calls >/dev/null
as ': >"$ST/on"; stage_all() { rm -f "$ST/on"; }; cmd_stages --round'
got=$(calls)
[ -z "$got" ] && [ "$(side)" = "$before" ] || fail "turned off during a round" "$got $(side)" "$before"
as 'cmd_stages on'
: >"$D/lock"
(sleep 2; rm -f "$D/lock") &
as 'cmd_stages off' || fail "off, with a round under way" "$(cat "$T/err")" "exit 0"
sees "off, with a round under way" "$before"
echo "ok (turned off while a round is under way: it waits for it, and nothing comes back)"

# A round was killed a moment ago. Its lock is old enough to take over only in the third minute, as on Linux, by a clock
# of our own: each "sleep" is a second.
as 'cmd_stages on'
: >"$D/lock"
as 'n=0; sleep() { n=$((n + 1)); [ "$n" -lt 180 ] || touch -t 202001010000 "$ST/lock"; }; cmd_stages off' ||
  fail "off, after a round that was killed" "$(cat "$T/err")" "exit 0"
sees "off, after a round that was killed" "$before"
echo "ok (turned off right after a round was killed: it waits until that lock is old)"

# A tab of yours beside the board.
as 'cmd_stages on'
change '(.sessions[] | select(.label == "Sandboxes")) |= (.windows += [{window_id: "wy", "label": "mine too"}] | .blocks += [{block_id: "by", window_id: "wy", "label": "shell"}])'
as 'cmd_stages off'
has "a tab beside the board" 'Sandboxes [mine too]'
echo "ok (a tab that you opened beside the board stays when the board goes)"

# Off and on again beside the manager: one session Sandboxes, not two.
change '.sessions |= (map(select(.label != "Sandboxes")) + [{session_id: "sm", "label": "Sandboxes", windows: [{window_id: "wm", "label": "Manager"}], blocks: [{block_id: "agent", window_id: "wm", "label": "Manager"}]}])'
mkdir -p "$T/state/manager"
echo "sm agent " >"$T/state/manager/tab"
for i in 1 2; do
  as 'cmd_stages on'
  got=$(jq -r '[.sessions[] | select(.label == "Sandboxes") | [.windows[].label] | join("; ")] | join(" / ")' "$T/rex.json")
  [ "$got" = "Board; Manager" ] || fail "on beside the manager, time $i" "$got $(cat "$T/err")" "Board; Manager"
  as 'cmd_stages off'
  has "off beside the manager, time $i" 'Sandboxes [Manager]'
done
echo "ok (off and on again beside the manager: the board goes back to it)"
