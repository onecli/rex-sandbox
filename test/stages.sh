#!/bin/sh
# Stages: where the work of each sandbox stands, by the rules in bin/stages.jq. No Rex, no GitHub, no sandbox.
#
#   sh test/stages.sh
here=$(cd "$(dirname "$0")/.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is missing"; exit 1; }
fail() { printf 'FAIL (%s)\n  got  %s\n  want %s\n' "$1" "$2" "$3"; exit 1; }
rules=$(cat "$here/bin/stages.jq") || exit 1
# is <what> <jq that answers a string> <the string>
is() {
  got=$(jq -nr "$rules
    def T(\$s; \$d): {block: \"\", tty: \"pts/1\", dir: \$d, kind: \"jcode\", sid: \$s};
    def A(\$i; \$last; \$busy; \$p): {id: \$i, last: \$last, busy: \$busy, parent: \$p};
    def P(\$n; \$d): {number: \$n, url: \"u\(\$n)\", state: \"OPEN\", draft: false, asked: 0, review: \"\", ci: \"green\", by: null, dir: \$d};
    # A sandbox with a tab for each terminal, all made in the same second.
    def B(\$terms; \$agents; \$prs): {name: \"x\", awake: true, prs: \$prs, status: {},
      blocks: [\$terms | to_entries[] | {block_id: \"block:00000000\(.key + 1)000-1\", window_id: \"w\(.key + 1)\", host: \"h\"}],
      seen: {agents: \$agents, repos: [], terms: [\$terms | to_entries[] | .value + {block: \"block:00000000\(.key + 1)0ff-2\"}]}};
    def show: .stage + \": \" + ([.tabs[] | \"\(.window) \(.say)\"] | join(\" | \"));
    $2" 2>&1)
  [ "$got" = "$3" ] || fail "$1" "$got" "$3"
  echo "ok ($1)"
}

# ---- several agents in one sandbox
is "one asks and one works: the one that asks goes first" \
  'B([T("a"; "/h"), T("b"; "/h")]; [A("a"; ""; true; null), A("b"; "Which database?"; false; null)]; []) | box | show' \
  'needs: w2 ❓ Which database? | w1 ⏳ at work'
is "what a helper asks is not for you, one at work is counted" \
  'B([T("a"; "/h")]; [A("a"; ""; true; null), A("h"; "May I?"; false; "a"), A("g"; ""; true; "a")]; []) | box | show' \
  'working: w1 ⏳ at work, 1 helper'
is "an agent that waits for its helpers" \
  'B([T("a"; "/h")]; [A("a"; "Started."; false; null), A("h"; ""; true; "a"), A("g"; ""; true; "a")]; []) | box | show' \
  'working: w1 ⏳ 2 helpers at work'
is "a helper is counted with the agent that started it" \
  'B([T("a"; "/h"), T("b"; "/h")]; [A("a"; "Done."; false; null), A("b"; ""; true; null), A("h"; ""; true; "b")]; []) | box | show' \
  'needs: w1 👀 finished, have a look | w2 ⏳ at work, 1 helper'
is "a tab with a shell says nothing" \
  'B([T("a"; "/h"), (T(""; "/h") | .kind = "")]; [A("a"; ""; true; null)]; []) | box | show' 'working: w1 ⏳ at work'

# ---- what an answer leaves to you
is "the last question of an answer, without what is before it" '"All done.\n\nThe tests pass. **Merge it?**" | question' 'Merge it?'
is "a choice with no question mark" \
  '"**Your choice**\n- **a.** PR state only. **My pick to start.**\n- **b.** a, plus working.\n- **c.** Leave it.\n\nIf you say **a**, I can write the task." | question' \
  'pick a, b or c'
is "a list of what was done is no choice" '"Done:\n1. Fixed the name\n2. Ran the tests\nAll green." | question | tostring' 'null'
is "a question that was answered further down" '"Why did it fail?\na\nb\nc\nd\ne\nf\nIt is fixed." | question | tostring' 'null'

# ---- pull requests
is "a pull request goes to the tab in its folder, a broken one first" \
  'B([T("a"; "/h/one"), T("b"; "/h/two")]; [A("a"; "ok"; false; null), A("b"; "ok"; false; null)]; [P(8; "/h/one"), (P(7; "/h/two") | .ci = "red")]) | box | show' \
  'needs: w2 ⚠️ #7 CI is red | w1 ✅ #8 ready'
is "a folder whose name begins the same is another one" \
  'B([T("a"; "/h/one"), T("b"; "/h/one-two")]; [A("a"; "ok"; false; null), A("b"; "ok"; false; null)]; [P(9; "/h/one-two")]) | box | show' \
  'needs: w1 👀 finished, have a look | w2 ✅ #9 ready'
is "one in no agent's folder goes to the first" \
  'B([T("a"; "/h/one"), T("b"; "/h/two")]; [A("a"; "ok"; false; null), A("b"; ""; true; null)]; [P(9; "/h/three")]) | box | show' \
  'needs: w1 ✅ #9 ready | w2 ⏳ at work'
is "one that is not ready is named, not dropped, and so is who pushed" \
  'B([T("a"; "/h")]; [A("a"; "ok"; false; null)]; [P(5; "/h"), (P(6; "/h") | .ci = "running" | .by = "guy")]) | box | show' \
  'needs: w1 ✅ #5 ready, #6 CI running (guy pushed)'
is "none is ready" \
  'B([T("a"; "/h")]; [A("a"; "ok"; false; null)]; [(P(5; "/h") | .draft = true), (P(6; "/h") | .asked = 1)]) | box | show' \
  'waiting: w1 🕐 #5 draft, #6 in review'
is "merged counts before closed" \
  'B([T("a"; "/h")]; [A("a"; "ok"; false; null)]; [(P(9; "/h") | .state = "CLOSED"), (P(8; "/h") | .state = "MERGED")]) | box | show' 'done: w1 🏁 #8 merged'
gh='[{number: 5, url: "u", state: "OPEN", isDraft: false, reviewRequests: [], reviewDecision: "", statusCheckRollup: [{conclusion: "SUCCESS"}, {conclusion: "", status: "IN_PROGRESS"}],
  commits: [{authors: [{login: "me"}]}, {authors: [{login: "guy"}]}]}]'
is "what gh answers: a check that still runs, and a push that was not yours" "$gh | pulls(\"me\"; \"o/r\"; \"b\"; \"/h\") | .[0] | \"\\(.ci) \\(.by)\"" 'running guy'
is "your own push is not news" "$gh | pulls(\"guy\"; \"o/r\"; \"b\"; \"/h\") | .[0].by | tostring" 'null'
ci() { is "$1" "[{number: 5, url: \"u\", state: \"OPEN\", statusCheckRollup: $2}] | pulls(\"me\"; \"o/r\"; \"b\"; \"/h\") | .[0].ci" "$3"; }
ci "a check that was cancelled is not green" '[{conclusion: "SUCCESS"}, {conclusion: "CANCELLED"}]' red
ci "nor is an answer that is not known here" '[{conclusion: "SOMETHING_NEW"}]' red
ci "one that was skipped is, and so is a plain status" '[{conclusion: "SKIPPED"}, {conclusion: "NEUTRAL"}, {state: "SUCCESS"}]' green
ci "one that failed counts before one that still runs" '[{conclusion: "FAILURE"}, {conclusion: ""}]' red
two='[(P(5; "/h") | .url = "uA" | .of = ["acme/shop", "b"]), (P(5; "/h") | .url = "uB" | .of = ["acme/cart", "b"]), P(6; "/h")]'
is "the same number in two repositories: each has its name and its own link" \
  "[B([T(\"a\"; \"/h\")]; [A(\"a\"; \"ok\"; false; null)]; $two) | box | .since = 0] | (.[0].tabs[0].say) + \" => \" + (board(0; 160; 40).urls | join(\",\"))" \
  '✅ shop#5 cart#5 #6 ready => uA,uB,u6'
is "what an agent says cannot steer the terminal it is shown in" \
  'B([T("a"; "/h")]; [A("a"; "Go \u001b[2J\u001b]8;;http://x\u0007on\u009b1A?"; false; null)]; []) | box | .tabs[0].say' '❓ Go [2J]8;;http://xon1A?'

is "a teammate has it in hand: in review, though nobody was asked" \
  'B([T("a"; "/h")]; [A("a"; "ok"; false; null)]; [(P(5; "/h") | .by = "guy" | .with = "guy"), (P(6; "/h") | .with = "ann")]) | box | show' \
  'waiting: w1 🕐 #5 in review, #6 in review by ann (guy pushed)'
is "approved or red, it is yours again" \
  '[{review: "APPROVED"}, {ci: "red"}] | map(. as $x | B([T("a"; "/h")]; [A("a"; "ok"; false; null)]; [P(5; "/h") + {with: "guy"} + $x]) | box | show) | join(" / ")' \
  'needs: w1 ✅ #5 approved, merge? / needs: w1 ⚠️ #5 CI is red'
# with <what> <who opened it> <who pushed last> <who reviewed> <their association> <the commit they saw> <who has it>
with() {
  is "$1" "[{number: 5, author: {login: \"$2\"}, commits: [{oid: \"c2\", authors: [{login: \"$3\"}]}],
    reviews: [{author: {login: \"$4\"}, authorAssociation: \"$5\", state: \"COMMENTED\", commit: {oid: \"$6\"}}]}] | pulls(\"me\"; \"o/r\"; \"b\"; \"/h\") | .[0].with | tostring" "$7"
}
with "in hand: a teammate pushed last" me guy x NONE c1 guy
with "in hand: a teammate reviewed after your push" me me guy MEMBER c2 guy
with "your push after a review takes it back" me me guy MEMBER c1 null
with "a bot that reviews has nothing in hand" me me greptile-apps NONE c2 null
with "a bot that pushes has nothing in hand" me 'fix[bot]' x NONE c1 null
with "what somebody else opened waits for you" guy guy x NONE c1 null

# ---- agents that tell Rex themselves
claude='B([(T(""; "/h") | .kind = "claude")]; []; [])'
is "Claude Code asks" \
  "$claude | .status = {\"block:000000001000-1\": {records: [{app: \"claude-code\", state: \"blocked\", kind: \"question\", msg: \"answer: Which one? (Postgres · SQLite)\"}]}} | box | show" \
  'needs: w1 ❓ Which one? (Postgres · SQLite)'
is "Claude Code works, and nothing is written over what it says" \
  "$claude | .status = {\"block:000000001000-1\": {records: [{app: \"claude-code\", state: \"working\"}]}} | box | show + \" \" + (.tabs[0].tty | tostring)" \
  'working: w1 ⏳ at work null'
is "Claude Code wants a permission" '{records: [{app: "claude-code", state: "blocked", kind: "permission"}]} | told.asks' 'may it go on?'
is "what this wrote for jcode is not an agent's own word" '{records: [{app: "jcode", state: "idle"}]} | told | tostring' 'null'

# ---- tabs, sleep, and a row that was closed
is "a terminal of an older session is left out" \
  'match_tabs([{block_id: "block:01a2c676-0e31-7b0a", window_id: "w"}]; [{block: "block:01a2c21f-00a5-78af", sid: "old"}, {block: "block:01a2c676-0f7b-751f", sid: "now"}]) | map(.sid) | join(" ")' 'now'
is "asleep: what was seen last, its agent not at work, and nothing written to it" \
  'B([T("a"; "/h")]; [A("a"; "Which one?"; true; null)]; []) | (box | .seen) as $s | .awake = false | .seen = $s | .blocks = [{block_id: "block:n", window_id: "w1"}] | box | show + " " + (.tabs[0].state | tostring)' \
  'needs: w1 ❓ Which one? (asleep) null'
is "asleep and never seen awake" '{name: "x", awake: false, blocks: [{block_id: "n", window_id: "w1"}], seen: null, prs: []} | box | show' 'unknown: w1 not looked at yet (asleep)'
is "its row was closed" 'B([]; [A("a"; "ok"; false; null)]; [P(5; "/h")]) | box | show' 'needs: null ✅ #5 ready (no tab open)'

# ---- the board
under='B([T("a"; "/h")]; [A("a"; "Go on?"; false; null)]; [P(5; "/h"), (P(6; "/h") | .ci = "running"), (P(4; "/h") | .state = "MERGED")])'
is "an agent asks: its pull requests are in a line of their own" "$under | box | .tabs[0] | .say + \" / \" + .under" '❓ Go on? / #5 ready  #6 CI running'
is "a tab that names them all has no such line" 'B([T("a"; "/h")]; [A("a"; "ok"; false; null)]; [P(5; "/h")]) | box | .tabs[0].under | tostring' ''
is "#51 is not #5" '[P(5; "/h")] as $p | "see #51" | under($p)' '#5 ready'
is "that line says who pushed" '[P(5; "/h"), (P(6; "/h") | .ci = "running" | .by = "guy")] as $p | "Go on?" | under($p)' '#5 ready  #6 CI running (guy pushed)'
snt='{"u5": {head: "c1"}}'
is "you sent it to review where GitHub does not see it" \
  "B([T(\"a\"; \"/h\")]; [A(\"a\"; \"ok\"; false; null)]; [P(5; \"/h\") | .head = \"c1\"] | sent($snt)) | box | show" 'waiting: w1 🕐 #5 sent to review'
is "a push after that takes it back" \
  "B([T(\"a\"; \"/h\")]; [A(\"a\"; \"ok\"; false; null)]; [P(5; \"/h\") | .head = \"c2\"] | sent($snt)) | box | show" 'needs: w1 ✅ #5 ready'
is "sent, and then: approved, changes asked, red, a teammate has it" \
  "[{review: \"APPROVED\"}, {review: \"CHANGES_REQUESTED\"}, {ci: \"red\"}, {with: \"guy\"}] | map(. as \$x | B([T(\"a\"; \"/h\")]; [A(\"a\"; \"ok\"; false; null)]; [P(5; \"/h\") + {head: \"c1\"} + \$x] | sent($snt)) | box | .tabs[0] | .say + (.acts | length | tostring)) | join(\" / \")" \
  '✅ #5 approved, merge?0 / ⚠️ #5 changes asked0 / ⚠️ #5 CI is red0 / 🕐 #5 in review by guy0'
is "a note is over once it is red, answered or merged, and the others stand" \
  '[P(1; "/h"), (P(2; "/h") | .ci = "red"), (P(3; "/h") | .review = "CHANGES_REQUESTED"), (P(4; "/h") | .state = "MERGED")] as $p
    | {u1: 1, u2: 1, u3: 1, u4: 1, u9: 1} | still_sent($p) | keys | join(" ")' 'u1 u9'
is "green, but it cannot be merged: it needs you, and has no button" \
  'B([T("a"; "/h")]; [A("a"; "ok"; false; null)]; [P(5; "/h") + {conflict: true, head: "c1"}]) | box | show + " " + (.tabs[0].acts | length | tostring)' 'needs: w1 ⚠️ #5 has conflicts 0'
is "at work, with conflicts: in the line under it" \
  'B([T("a"; "/h")]; [A("a"; ""; true; null)]; [P(5; "/h") + {conflict: true}]) | box | .tabs[0].under' '#5 has conflicts'
is "what gh says of conflicts" \
  '[{mergeable: "CONFLICTING"}, {mergeable: "MERGEABLE"}, {mergeable: "UNKNOWN"}] | pulls("me"; "o/r"; "b"; "/h") | map(.conflict) | tostring' '[true,false,null]'
is "GitHub does not know for a moment: as it was, until a push" \
  '[{url: "u", head: "c1", conflict: null}, {url: "v", head: "c2", conflict: null}] | kept([{url: "u", head: "c1", conflict: true}, {url: "v", head: "c1", conflict: true}]) | map(.conflict) | tostring' '[true,null]'
is "a sandbox named after a pull request" \
  '{repos: [["o/kb", "main", "/kb"], ["o/r", "pr-20-x", "/r"]]} | [named("pr-20-x"), named("pr-7"), named("pr-next"), named("api")] | map("\(.repo) \(.number)") | join(", ")' 'o/r 20, o/kb 7'
is "its button, and the one that undoes it" \
  "[P(5; \"/h\"), P(6; \"/h\") | .head = \"c1\"] | sent($snt) | [B([T(\"a\"; \"/h\")]; [A(\"a\"; \"ok\"; false; null)]; .) | box | .since = 0] | board(0; 120; 40) | [.hits[] | select(.act) | \"\(.act) \(.url) \(.to - .from + 1)\"] | join(\", \")" \
  'unsent u5 4, sent u6 16'
plain='gsub("\u001b\\[[0-9;]*m"; "") | gsub("\u001b\\]8;;[^\u001b]*\u001b\\\\"; "")'
is "the board: a key before each pull request, and what the keys open" \
  "[$under | box | .since = 0] | board(0; 120; 40) | (.text | $plain | split(\"\\n\") | map(sub(\"^ +\"; \"\")) | join(\"|\")) + \" => \" + (.urls | join(\",\"))" \
  '|🟠 NEEDS YOU  1||⛵ x                     ❓ Go on?|[1] #5 ready  [2] #6 CI running| => u5,u6'
is "the board: for how long it is at work" '[B([T("a"; "/h")]; [A("a"; ""; true; null)]; []) | box | .since = 0] | board(130; 120; 40) | .text | contains("at work, 2 min") | tostring' 'true'
is "the board on a phone: whole words, and each pull request on a line of its own" \
  "[$under | box | .since = 0 | .tabs[0].say = \"❓ Do you want me to check what changed in it and go on?\"] | board(0; 40; 40) | (.text | $plain | split(\"\\n\") | join(\"|\"))" \
  '| 🟠 NEEDS YOU  1|| ⛵ x|    ❓ Do you want me to check what|       changed in it and go on?|       [1] #5 ready|       [2] #6 CI running|'
is "two pull requests in one word: each has its key and its link" \
  '{"#5": "u5", "#6": "u6"} as $l | "see (#5/#6)?" | words($l; ["u5", "u6"]; "0"; null) | [.[][] | .s + (if .to.url and .style == "4" then "=" + .to.url else "" end)] | join("|")' \
  'see|[1] |(|#5=u5|/|[2] |#6=u6|)?'
is "a long word of wide letters fits its window, by columns" \
  '([range(60)] | map("\u6f22") | join("")) as $t | ([$t | words({}; []; "0"; null)[]] | wrap(20; 2; .; "0"; null)) | map(width) | tostring' '[19]'
is "a line that is cut keeps the links of what is left of it" \
  '{"#5": "u5"} as $l | wrap(20; 1; ("see #5 and then some more words" | words($l; ["u5"]; "0"; null)); "0"; null) | [.[0][] | select(.to.url and .style == "4") | .s] + [.[0] | width <= 20] | tostring' '["#5",true]'
is "a button of a long repository name fits a phone" \
  "[P(5; \"/h\") | .head = \"c1\" | .tag = \"a-very-long-name-of-a-repository-indeed#5\"] | [B([T(\"a\"; \"/h\")]; [A(\"a\"; \"ok\"; false; null)]; .) | box | .tabs[0].acts[0].pr = \"a-very-long-name-of-a-repository-indeed#5\" | .since = 0] | board(0; 40; 40) | .text | $plain | split(\"\\n\") | map(select(contains(\"Sent to review\")) | cols <= 40) | tostring" '[true]'
is "what the manager wrote cannot steer the terminal either" \
  "[$under | box | .since = 0] | board(200; 120; 40; {x: {at: 20, text: \"Go \u001b[2J\u0007on\"}}) | .text | split(\"\\n\") | map(select(contains(\"manager\")))[0] | contains(\"\u001b[2J\") | tostring" 'false'
is "a low window: no air, then what fits" "[range(9) as \$i | $under | box | .since = 0] | [board(0; 120; 40, 24, 10) | .text | split(\"\\n\") | length] | tostring" '[30,20,7]'
is "a click on the name and on a pull request" \
  "[$under | box | .since = 0 | .session = \"s\"] | board(0; 120; 40).hits | [(.[] | select(.row == 4 and .from == 5) | \"\\(.session) \\(.window)\"), (.[] | select(.row == 5) | .url)] | unique | join(\" \")" 's w1 u5 u6'
is "the board: what the manager told its agent last, and when" \
  "[$under | box | .since = 0] | board(200; 120; 40; {x: {at: 20, text: \"CI is red on #5.\\nFix it.\"}}) | .text | $plain | split(\"\\n\") | map(select(contains(\"manager\")))[0] | sub(\"^ +\"; \"\")" \
  '↳ manager: CI is red on #5. Fix it., 3 min ago'
