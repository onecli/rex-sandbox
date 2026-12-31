#!/bin/bash
# agents.sh: what the agents of this sandbox are doing, for the stages in the Rex sidebar ("rex-sandbox stages", which
# sends this file over ssh and reads one line of JSON). It only reads.
#
#   {"terms": [{"block", "tty", "dir", "kind", "sid"}],   the terminals, by the name Rex gave each in here
#    "agents": [{"id", "busy", "last", "parent"}],        jcode's sessions: at work or not, and how the last answer ended
#    "repos": [["owner/name", "branch", "folder"]]}       what is checked out, for the pull requests
#
# Only jcode is read here. An agent that reports to Rex itself, as Claude Code does, is asked there.
NOTE=$HOME/.config/rex-sandbox/open
J=$HOME/.jcode
SEP=$'\037'

# The terminals that are open now, with what remember.sh noted of each (at most 20 seconds ago).
terms=""
while read -r pid tty; do
  block=$(tr '\0' '\n' <"${PROC:-/proc}/$pid/environ" 2>/dev/null | sed -n 's/^REX_BLOCK=//p' | head -1)
  [ -n "$block" ] || continue
  IFS=$SEP read -r _ _ dir kind sid _ <<EOF
$(grep "^$block$SEP" "$NOTE" 2>/dev/null | head -1)
EOF
  terms="$terms$block$SEP$tty$SEP$dir$SEP$kind$SEP$sid
"
done <<EOF
$(ps -eo pid=,tty=,stat= 2>/dev/null | awk '$2 ~ /^pts/ && $3 ~ /s/ { print $1, $2 }')
EOF

# jcode's sessions: those on its list, and those in a terminal. It takes one off its list that was quiet for long,
# with its tab still open and its question still waiting.
ids=$({
  ls "$J/active_pids" 2>/dev/null
  printf '%s' "$terms" | awk -F "$SEP" '$4 == "jcode" { print $5 }'
} | grep -E '^[A-Za-z0-9_-]+$' | sort -u)
agents=$(for id in $ids; do
  busy=false
  [ ! -e "$J/streaming_pids/$id" ] || busy=true
  # The last thing it said, from the end of what is written behind the session's file, else from that file. The end of
  # it is enough: that is where a question is.
  # shellcheck disable=SC2016
  said='[.[]? | select(.role == "assistant") | .content | if type == "string" then . else [.[]? | select(.type == "text") | .text] | join("\n") end
    | select(test("[^\\s]"))] | last // empty | sub("\\s+$"; "") | .[-1200:]'
  last=$(jq -c -R 'fromjson? | .append_messages // empty' "$J/sessions/$id.journal.jsonl" 2>/dev/null | jq -rs "add // [] | $said" 2>/dev/null)
  [ -n "$last" ] || last=$(jq -r ".messages // [] | $said" "$J/sessions/$id.json" 2>/dev/null)
  jq -cn --arg id "$id" --argjson busy "$busy" --arg last "$last" --arg parent "$(jq -r '.parent_id // empty' "$J/sessions/$id.json" 2>/dev/null)" \
    '{id: $id, busy: $busy, last: $last, parent: (if $parent == "" then null else $parent end)}'
done)

repos=$(for g in "$HOME"/*/.git "$HOME"/*/*/.git; do
  [ -e "$g" ] || continue
  r=${g%/.git}
  url=$(git -C "$r" remote get-url origin 2>/dev/null)
  url=${url%.git}
  # git@host:owner/name and https://host/owner/name alike.
  name=$(printf '%s' "$url" | tr ':' '/' | awk -F/ 'NF >= 2 { print $(NF - 1) "/" $NF }')
  [ -n "$name" ] || continue
  jq -cn --arg n "$name" --arg b "$(git -C "$r" branch --show-current 2>/dev/null)" --arg d "$r" '[$n, $b, $d]'
done)

printf '%s' "$terms" | jq -R 'split("\u001f") | select(length == 5) | {block: .[0], tty: .[1], dir: .[2], kind: .[3], sid: .[4]}' |
  jq -cs --argjson agents "$(printf '%s' "$agents" | jq -cs .)" --argjson repos "$(printf '%s' "$repos" | jq -cs .)" \
    '{terms: ., agents: $agents, repos: $repos}'
