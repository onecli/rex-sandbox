#!/bin/sh
# The manager (bin/manager.sh, bin/manager.jq): what it is told and when, and what it may tell an agent. With a pretend
# Rex and a board that is written here: no GitHub, no sandbox.
#
#   sh test/manager.sh
here=$(cd "$(dirname "$0")/.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is missing"; exit 1; }
fail() { printf 'FAIL (%s)\n  got  %s\n  want %s\n' "$1" "$2" "$3"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/rex-sandbox-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
export T
mkdir -p "$T/bin" "$T/state/sessions"
cat >"$T/bin/rex" <<'EOF'
#!/bin/bash
# Its sessions are in $T/rex.json. What is sent, split or made lands in $T/calls.
J=$T/rex.json
said() { echo "$*" >>"$T/calls"; }
[ "$1" != --autostart=false ] || shift
case "$1" in
  send) [ ! -f "$T/deaf" ] || exit 1; said "send $4 $6: $(printf '%s' "${!#}" | tr '\n' '|')"; exit 0 ;;
  capture) printf 'the screen of %s\n' "$5"; exit 0 ;;
  split)
    said "split above $5: ${*: -3}"
    jq --arg s "$3" '(.sessions[] | select(.session_id == $s) | .blocks) += [{block_id: "view", window_id: "wm"}]' "$J" >"$J.new" && mv "$J.new" "$J"
    echo '{"block_id": "view"}'
    exit 0
    ;;
esac
[ "$1 $2" = "api call" ] || { echo "the pretend rex does not know: $*" >&2; exit 1; }
m=$3 a=${4:-"{}"}
case "$m" in
  session.list) jq -c '{sessions: [.sessions[] | {session_id: .session_id, "label": .label}]}' "$J" ;;
  session.list_blocks) jq -c --argjson a "$a" '.sessions[] | select(.session_id == $a.session_id) | {blocks: .blocks}' "$J" ;;
  block.method)
    b=$(printf '%s' "$a" | jq -r .block_id)
    case "$(printf '%s' "$a" | jq -r .method)" in
      process) jq -c --arg b "$b" '{foreground: {pid: (.pids[$b] // null)}}' "$J"; exit 0 ;;
      input) said "type $b: $(printf '%s' "$a" | jq -r '[.args.parts[] | .key // .paste] | join(" | ")')"; exit 0 ;;
    esac
    jq -c --argjson a "$a" '.status[$a.block_id] // {records: []}' "$J" ;;
  session.create)
    said "create $(printf '%s' "$a" | jq -r .label)"
    jq --argjson a "$a" '.sessions += [{session_id: "sm", "label": $a.label, blocks: []}]' "$J" >"$J.new" && mv "$J.new" "$J"
    echo '{"session_id": "sm"}'
    ;;
  session.transfer_window)
    said "move $(printf '%s' "$a" | jq -r '.window_id + " to " + .to_session_id')"
    jq --argjson a "$a" '[.sessions[] | select(.session_id == $a.session_id) | .blocks[] | select(.window_id == $a.window_id)] as $x
      | (.sessions[] | select(.session_id == $a.session_id) | .blocks) |= map(select(.window_id != $a.window_id))
      | (.sessions[] | select(.session_id == $a.to_session_id) | .blocks) += $x' "$J" >"$J.new" && mv "$J.new" "$J"
    echo '{}'
    ;;
  session.new_window)
    said "tab $(printf '%s' "$a" | jq -r '.window_label + ": " + (.layout.block.options.command[3:] | join(" ")) + " in " + (.layout.block.options.cwd | sub(".*/"; ""))')"
    jq --argjson a "$a" '(.sessions[] | select(.session_id == $a.session_id) | .blocks) += [{block_id: "agent", window_id: "wm"}]' "$J" >"$J.new" && mv "$J.new" "$J"
    echo '{"window_id": "wm", "block_ids": ["agent"]}'
    ;;
  *) echo "the pretend rex does not know: $m" >&2; exit 1 ;;
esac
EOF
# What runs as which process, a line each: "<pid> <command>".
cat >"$T/bin/ps" <<'EOF'
#!/bin/sh
for p; do :; done
grep "^$p " "$T/ps" 2>/dev/null | cut -d' ' -f2- | grep .
EOF
# Whose child is whose, a line each: "<parent> <child>".
cat >"$T/bin/pgrep" <<'EOF'
#!/bin/sh
grep "^$2 " "$T/children" 2>/dev/null | cut -d' ' -f2 | grep .
EOF
chmod +x "$T/bin/rex" "$T/bin/ps" "$T/bin/pgrep"

# as <bash>: runs it in rex-sandbox as it is read.
as() {
  env HERE="$here" "PATH=$T/bin:$PATH" JCODE_HOME="$T/jcode" REX_SANDBOX_HOME="$T/state" REX_SANDBOX_REX="$T/bin/rex" bash -c '
    . "$HERE/bin/rex-sandbox" || exit 1
    . "$HERE/bin/stages.sh" || exit 1
    . "$HERE/bin/manager.sh" || exit 1
    SELF=/self
    '"$1" >"$T/out" 2>"$T/err"
}
# The folder of the board, which each Rex server has of its own.
as 'echo "$ST"'
D=$(cat "$T/out")
mkdir -p "$D"
calls() { [ ! -f "$T/calls" ] || tr '\n' ',' <"$T/calls"; rm -f "$T/calls"; }
is() { [ "$2" = "$3" ] || fail "$1" "$2" "$3"; echo "ok ($1)"; }
has() { case "$2" in *"$3"*) echo "ok ($1)" ;; *) fail "$1" "$2" "$3" ;; esac; }
M=$T/state/manager
# board <jq that answers the list>: with tab(<window>; <stage>; <say>) and box(<name>; <session>; <tabs>)
board() {
  jq -cn 'def tab($w; $st; $say): {window: $w, tty: "pts/0", kind: "jcode", stage: $st, rank: 0, say: $say, state: "idle", under: ""};
    def box($n; $s; $tabs): {name: $n, stage: $tabs[0].stage, rank: 0, tabs: $tabs, links: {}, session: $s, since: 0}; '"$1" >"$D/board.json"
}
old() { perl -e 'utime time - 600, time - 600, @ARGV' "$1"; }
cat >"$T/rex.json" <<'EOF'
{"status": {}, "sessions": [
  {"session_id": "sa", "label": "⛵ api", "blocks": [{"block_id": "ba", "window_id": "window:aaaa", "host": "h1"}]},
  {"session_id": "sb", "label": "⛵ web", "blocks": [{"block_id": "b1", "window_id": "window:1111", "host": "h2"}, {"block_id": "b2", "window_id": "window:2222", "host": "h2"}]}]}
EOF
: >"$D/on"

# ---- what is news
board '[box("api"; "sa"; [tab("window:aaaa"; "working"; "⏳ at work")]),
        box("web"; "sb"; [tab("window:1111"; "needs"; "⚠️ #7 CI is red"), tab("window:2222"; "waiting"; "🕐 #8 draft")])]'
as 'cmd_manager on --dry' || fail "on, dry" "$(cat "$T/err")" "it is on"
is "it has an example of instructions to begin with" "$(head -1 "$M/instructions.md")" "Keep everything moving so I don't have to chase it."
as 'manager_round'
out=$(cat "$M/outbox")
has "the first time: what it is" "$out" "You are the manager of your owner's sandboxes."
has "what needs someone, with the tab's name where a sandbox has several agents" "$out" "[Board] web 1111: ⚠️ #7 CI is red"
has "and your instructions, in full" "$out" "- If CI fails on a pull request"
case "$out" in *"api"*"at work"* | *"#8 draft"*) fail "one at work or waiting is no news" "$out" "neither" ;; esac
echo "ok (one at work, and one that waits, are no news)"

rm -f "$M/outbox"
as 'manager_round'
is "nothing new, nothing told" "$(cat "$M/outbox" 2>/dev/null)" ""

board '[box("api"; "sa"; [tab("window:aaaa"; "waiting"; "🕐 #5 draft")]),
        box("web"; "sb"; [tab("window:1111"; "needs"; "⚠️ #7 CI is red"), tab("window:2222"; "waiting"; "🕐 #8 draft")])]'
as 'manager_round'
is "told a moment ago: it waits" "$(cat "$M/outbox" 2>/dev/null)" ""
old "$M/woke"
as 'manager_round'
out=$(cat "$M/outbox")
has "an agent that stopped with its work open" "$out" "[Board] api: stopped with its work open: 🕐 #5 draft"
has "your instructions are not said again" "$out" "are as you last read them"
case "$out" in *"You are the manager"* | *"#7"*) fail "what it knows is not told again" "$out" "only api" ;; esac
echo "ok (what it was told is not told again)"

rm -f "$M/outbox"
board '[box("api"; "sa"; [tab("window:aaaa"; "waiting"; "🕐 #5 draft (asleep)")]),
        box("web"; "sb"; [tab("window:1111"; "done"; "🏁 #7 merged"), tab("window:2222"; "waiting"; "🕐 #8 draft")])]'
old "$M/woke"
as 'manager_round'
out=$(cat "$M/outbox")
has "what is done" "$out" "[Board] web 1111: 🏁 #7 merged"
case "$out" in *api*) fail "a sandbox that went to sleep is no news" "$out" "no api" ;; esac
echo "ok (a sandbox that went to sleep is no news)"

rm -f "$M/outbox"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ Go on?") | .under = "#5 CI running"])]'
old "$M/woke"
as 'manager_round'
has "a question, with its pull requests under it" "$(cat "$M/outbox")" "[Board] api: ❓ Go on? · #5 CI running"
rm -f "$M/outbox"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ Go on?") | .under = "#5 ready"])]'
old "$M/woke"
as 'manager_round'
is "CI that ran and is green, under the same question, is no news" "$(cat "$M/outbox" 2>/dev/null)" ""
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ Go on?") | .under = "#5 CI is red"])]'
as 'manager_round'
has "CI that turned red under it is" "$(cat "$M/outbox")" "[Board] api: ❓ Go on? · #5 CI is red"
rm -f "$M/outbox"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ Go on?") | .under = "#5 has conflicts"])]'
old "$M/woke"
as 'manager_round'
has "and so are conflicts" "$(cat "$M/outbox" 2>/dev/null)" "[Board] api: ❓ Go on? · #5 has conflicts"

rm -f "$M/outbox"
board '[box("api"; "sa"; [tab("window:aaaa"; "working"; "⏳ at work")])]'
as 'manager_round'
board '[box("api"; "sa"; [tab("window:aaaa"; "waiting"; "🕐 #5 draft (asleep)")])]'
old "$M/woke"
as 'manager_round'
is "one that was at work when it went to sleep did not stop" "$(cat "$M/outbox" 2>/dev/null)" ""
: >"$M/lock"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "⚠️ #5 CI is red")])]'
as 'manager_round'
is "a round while another is at it leaves it to that one" "$(cat "$M/outbox" 2>/dev/null)" ""
rm -f "$M/lock"
as 'manager_round'

rm -f "$M/outbox"
echo "Only tell me when CI is red." >"$M/instructions.md"
as 'manager_round'
out=$(cat "$M/outbox")
has "your instructions changed: told at once, though it was told a moment ago" "$out" "Only tell me when CI is red."
has "with no news of the board" "$out" "[Board] nothing new on the board"

# A round of the stages writes a new board while the manager is told of the old one.
rm -f "$M/outbox"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ The first?")])]'
cp "$D/board.json" "$T/first"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ The second?")])]'
cp "$D/board.json" "$T/second"
cp "$T/first" "$D/board.json"
old "$M/woke"
as 'file_time() { cp "$T/second" "$ST/board.json"; echo 0; }; manager_round'
old "$M/woke"
as 'manager_round'
is "a question that came while it was told of another is told too" "$(grep -c -e 'The first' -e 'The second' "$M/outbox")" 2

# ---- its tab
as 'cmd_manager off; cmd_manager on' || fail "on" "$(cat "$T/err")" "it is on"
is "a session of its own, the agent in the folder of its instructions, and those above it" "$(calls)" \
  "create Manager,tab Manager: manager $here/bin $T/state jcode in manager,split above agent: /self manager --show,"
is "its role is beside its instructions, for an agent that reads such files, and names the rex-sandbox that is its own" \
  "$(head -1 "$M/AGENTS.md" | cut -c1-19) / $(tail -1 "$M/CLAUDE.md")" "You are the manager / The rex-sandbox to use is this one, by its full path: /self"
as 'cmd_manager on'
is "on again: nothing is opened twice" "$(calls)" ""
as 'manager_round'
has "it is told in its terminal" "$(calls)" "send sm agent: You are the manager"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ Which database?")])]'
old "$M/woke"
jq '.status.agent = {records: [{app: "claude-code", state: "working"}]}' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
as 'manager_round'
is "not while it answers" "$(calls)" ""
jq '.status = {}' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
as 'manager_round'
has "and then it is" "$(calls)" "send sm agent: [Board] api: ❓ Which database?"
jq 'del(.sessions[] | select(.session_id == "sm"))' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "⚠️ #5 CI is red")])]'
old "$M/woke"
as 'manager_round'
is "its tab was closed: it is opened again, and nothing is typed to an agent that only just started" "$(calls)" \
  "create Manager,tab Manager: manager $here/bin $T/state jcode in manager,split above agent: /self manager --show,"
as 'manager_round'
out=$(calls)
has "the new agent is told what it is" "$out" "send sm agent: You are the manager"
has "and all that needs someone" "$out" "[Board] api: ⚠️ #5 CI is red"
jq 'del(.sessions[].blocks[] | select(.block_id == "view"))' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
as 'manager_round'
is "only your instructions were closed: they are back, and the agent is the same" "$(calls)" "split above agent: /self manager --show,"
# Beside the board, in the session Sandboxes (the board's shown.json says which that is).
jq '.sessions += [{session_id: "home", "label": "Sandboxes", blocks: [{block_id: "table", window_id: "wt", "label": "Board"}]}]' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
echo '{"heads": {"board": "home"}}' >"$D/shown.json"
as 'cmd_manager on'
is "open somewhere else: its tab moves beside the board, and the agent is the same" "$(calls) $(cat "$M/tab")" "move wm to home, home agent view"
as 'cmd_manager on'
is "once" "$(calls)" ""
as 'cmd_manager off'
jq '(.sessions[] | select(.session_id == "home") | .blocks) |= map(select(.block_id == "table"))' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
as 'cmd_manager on'
is "a new one opens beside the board" "$(calls) $(cat "$M/tab")" "tab Manager: manager $here/bin $T/state jcode in manager,split above agent: /self manager --show, home agent view"
calls >/dev/null

# ---- after a restart of the computer: the tabs are there, with a shell in each
mkdir -p "$T/jcode/client_sessions"
pids() { jq --argjson p "$1" '.pids = $p' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"; }
printf '%s\n' '11 jcode' '12 /bin/bash /self manager --show' '13 /bin/bash /self stages --board' '21 -zsh' '22 /bin/zsh' '23 -/bin/bash --login' >"$T/ps"
echo session_owl_1 >"$T/jcode/client_sessions/11"
pids '{"agent": 11, "view": 12, "table": 13}'
as 'manager_round; stage_board_back home'
calls >/dev/null
is "the agent's conversation is remembered" "$(cat "$M/session")" "session_owl_1"
as 'manager_round; stage_board_back home'
is "all of it runs: nothing is started" "$(calls)" ""
E="exec env 'REX_SANDBOX_HOME=$T/state' 'REX_SANDBOX_MANAGER_AGENT=jcode' '/self'"
pids '{"agent": 21, "view": 22, "table": 23}'
sum=$(cat "$M/sum")
as 'manager_round; stage_board_back home'
is "restarted: each starts again in its own pane" "$(calls)" \
  "type agent: ctrl+u | $E manager --agent | enter,type view: ctrl+u | $E manager --show | enter,type table: ctrl+u | $E stages --board | enter,"
is "and what the agent was told still stands" "$(cat "$M/sum")" "$sum"
cat >"$T/bin/jcode" <<'EOF'
#!/bin/sh
echo "jcode${*:+ $*} in ${PWD##*/}"
EOF
chmod +x "$T/bin/jcode"
as 'REX_SANDBOX_MANAGER_AGENT=$T/bin/jcode; cmd_manager --agent'
is "the agent goes on in its conversation, in its folder" "$(cat "$T/out")" "jcode --resume session_owl_1 in manager"
as 'REX_SANDBOX_MANAGER_AGENT=$T/bin/jcode; cmd_manager --agent'
is "tried once: after that it is a new one" "$(cat "$T/out")" "jcode in manager"
as 'REX_SANDBOX_MANAGER_AGENT="/x/claude --verbose"; manager_resume'
is "Claude Code goes on with the last one of the folder" "$(cat "$T/out")" "--continue"
as 'manager_round'
is "a conversation that is not known: a new agent, which is told all" "$(calls | grep -c 'manager --agent') $(ls "$M/sum" "$M/seen.json" 2>/dev/null)" "1 "
echo '31 /usr/bin/login -flp me' >>"$T/ps"
echo '31 11' >"$T/children"
pids '{"agent": 31, "view": 12}'
as 'manager_round'
is "the agent under a Mac's login is remembered too" "$(calls | grep -c 'manager --agent') $(cat "$M/session")" "0 session_owl_1"
pids '{"agent": 99, "view": 12}'
rm -f "$M/lock"
as 'manager_round'
is "no answer of what runs is no restart" "$(calls | grep -c 'manager --agent')" "0"
pids '{}'

# ---- tell and look
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "⚠️ #5 CI is red")]),
        box("web"; "sb"; [tab("window:1111"; "working"; "⏳ at work"), tab("window:2222"; "needs"; "❓ Go on?")]),
        box("old"; "sz"; [tab("window:zzzz"; "needs"; "❓ Which one? (asleep)")])]'
as 'cmd_tell api "CI is red on #5: the test of names fails. Fix it."' || fail "tell" "$(cat "$T/err")" "told"
is "tell: typed and sent to the agent's terminal" "$(calls)" "send sa ba: CI is red on #5: the test of names fails. Fix it.,"
is "and written down" "$(jq -r '.name + " / " + .about' "$M/log.jsonl")" "api / ⚠️ #5 CI is red"
as 'cmd_tell web "go on"'
has "several agents: one is named" "$(cat "$T/err")" "web has several agents, name one: 1111 (⏳ at work), 2222 (❓ Go on?)"
as 'cmd_tell web 2222 "Yes, go on."' || fail "tell a tab" "$(cat "$T/err")" "told"
is "by the name of its tab" "$(calls)" "send sb b2: Yes, go on.,"
as 'cmd_tell web 1111 "one more thing"'
has "an agent at work is left alone" "$(cat "$T/err")" "is at work"
as 'cmd_tell --queue web 1111 "one more thing"' || fail "tell --queue" "$(cat "$T/err")" "told"
is "but for what cannot wait" "$(calls)" "send sb b1: one more thing,"
as 'cmd_tell old "the first"'
has "one that sleeps is not woken" "$(cat "$T/err")" "old is asleep"
jq '(.sessions[] | select(.session_id == "sa") | .blocks) = [{block_id: "side", window_id: "window:aaaa", host: "h1"}, {block_id: "ba", window_id: "window:aaaa", host: "h1"}]' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
jq '.[0].tabs[0].block = "ba"' "$D/board.json" >"$T/x" && mv "$T/x" "$D/board.json"
as 'cmd_look api'
is "a tab with another pane of the sandbox beside the agent: the agent's own terminal" "$(cat "$T/out")" "the screen of ba"
jq '(.sessions[] | select(.session_id == "sa") | .blocks) |= map(select(.block_id == "ba"))' "$T/rex.json" >"$T/x" && mv "$T/x" "$T/rex.json"
as 'cmd_tell nobody "hello"'
has "one that is not there" "$(cat "$T/err")" "no sandbox named nobody"
for t in "All green, merge it." "Run gh pr merge 5 --squash" "then force-push the branch" "Please merge #5 now" "cut a release"; do
  as "cmd_tell api '$t'"
  has "what is your own to do is not asked of an agent: $t" "$(cat "$T/err")" "your owner's to do"
done
is "and nothing of it was sent" "$(calls)" ""
as 'cmd_tell api "Do not open a pull request yet, and say when it is ready to merge."' || fail "a word is not an order" "$(cat "$T/err")" "told"
is "to speak of merging is not to ask for it" "$(calls | cut -c1-12)" "send sa ba: "
as 'cmd_tell api "CI is still red, look again."' || fail "the third tell" "$(cat "$T/err")" "told"
calls >/dev/null
as 'cmd_tell api "And again."'
has "the same thing three times, and it is still so: it is yours now" "$(cat "$T/err")" "was told three times"
board '[box("api"; "sa"; [tab("window:aaaa"; "needs"; "❓ The test needs a key, which?")])]'
as 'cmd_tell api "Use the one of the vault."' || fail "something else" "$(cat "$T/err")" "told"
echo "ok (it says something else now: it can be told again)"
: >"$T/deaf"
as 'cmd_tell api "hello"'
has "Rex did not take it: it says so, and nothing is written down" "$(cat "$T/err") $(grep -c hello "$M/log.jsonl")" "Rex could not send it to api 0"
rm -f "$T/deaf"
as 'cmd_look api' || fail "look" "$(cat "$T/err")" "the screen"
is "look: the screen of the agent" "$(cat "$T/out")" "the screen of ba"
as 'cmd_manager'
has "what it did last" "$(cat "$T/out")" "told api: Use the one of the vault."

# ---- off
calls >/dev/null
as 'cmd_manager off; manager_round'
is "off: it is told nothing more, and your instructions are kept" "$(calls) $(cat "$M/instructions.md")" " Only tell me when CI is red."
