#!/bin/bash
# manager.sh: "rex-sandbox manager", "tell" and "look", read by bin/rex-sandbox after stages.sh when one is asked for.
# The manager is an agent in a tab of your own, here on this computer, that is told what changes on the board and may
# write to the agents of the sandboxes. What it does with that is yours to say, in one file of plain words.
#
#   manager on [--dry]   open its tab (your instructions above, the agent below) and tell it of the board from now on.
#                        With --dry nothing is opened or sent: what it would be told is written to manager/outbox
#   manager off          tell it nothing more. Its instructions and its conversation are kept
#                        (While it is on, a tab of it that you closed is opened again, with a new agent in it.)
#   manager              whether it is on, and what it told the agents last
#   manager --round      (run after each round of the stages) tell it what is news
#   manager --agent      (run in its tab after a restart) the agent, in the conversation that it had
#   manager --show       (run in its tab) your instructions. e edits them
#   tell [--queue] <name> [tab] <text>   type a message to the agent of a sandbox, and send it
#   look <name> [tab]                    the last screen of that agent
#
# The rules are in manager.jq, and what the manager is in manager-role.md. In $STATE/manager:
#   instructions.md  yours                       on    it is on             tab     "<session> <agent's block> <viewer's block>"
#   seen.json        what it was last told of    sum   of the instructions it last read
#   session          the agent's conversation, when it is a jcode, to go on with after a restart
#   woke             when it was last told       log.jsonl  every tell      outbox  what --dry would have sent
MG=$STATE/manager
MANAGER_EVERY=60
manager_rules() { rules; cat "$ROOT/bin/manager.jq"; }
# What the manager is, and which rex-sandbox is its own: an agent's shell may find an older one first.
manager_role() { cat "$ROOT/bin/manager-role.md" && printf '\nThe rex-sandbox to use is this one, by its full path: %s\n' "$SELF"; }
manager_alive() { # session block
  # (Not jq -e: with no answer at all, jq 1.6 says yes.)
  [ "$(api_s session.list_blocks "$1" | jq --arg b "$2" 'any(.blocks[]?; .block_id == $b)' 2>/dev/null)" = true ]
}

# The tab of an agent in a sandbox, by the board: M_SID, M_WIN, M_STAGE, M_SAY, M_ASLEEP, and its terminal M_BLOCK.
manager_tab() { # name tab
  local got no
  valid_name "$1" || die "$1 is no name of a sandbox"
  [ -s "$ST/board.json" ] || die "nothing was looked at yet. Turn the board on: rex-sandbox stages on"
  got=$(jq -c --arg n "$1" --arg t "$2" "$(manager_rules) tab_of(\$n; \$t)" "$ST/board.json") || die "the board could not be read"
  no=$(jq -r '.no // empty' <<<"$got")
  [ -z "$no" ] || die "$no"
  M_SID=$(jq -r .session <<<"$got") M_WIN=$(jq -r .window <<<"$got") M_STAGE=$(jq -r .stage <<<"$got")
  M_SAY=$(jq -r "$(manager_rules) .say | clean" <<<"$got") M_ASLEEP=$(jq -r .asleep <<<"$got")
  # The agent's own terminal, as the board matched it. A tab can hold another pane of the sandbox beside it.
  M_BLOCK=$(api_s session.list_blocks "$M_SID" | jq -r --arg w "$M_WIN" --arg b "$(jq -r '.block // empty' <<<"$got")" \
    '[.blocks[]? | select(.window_id == $w and .host)] | ([.[] | select(.block_id == $b)] + .)[0].block_id // empty')
  # (Asleep, its terminal is out of the tab, and the caller says so.)
  [ -n "$M_BLOCK" ] || [ "$M_ASLEEP" = true ] || die "$1 has no terminal in that tab now"
}

cmd_tell() {
  local queue="" name tab="" text stuck
  [ "${1:-}" != --queue ] || { queue=1; shift; }
  name=${1:-}
  case $# in
    2) text=$2 ;;
    3) tab=$2 text=$3 ;;
    *) die 'usage: rex-sandbox tell [--queue] <name> [tab] "<text>"' ;;
  esac
  need jq
  [ -n "${text//[[:space:]]/}" ] || die "there is nothing to tell"
  [ "$(jq -rn --arg t "$text" "$(manager_rules) \$t | owners")" != true ] ||
    die "that is your owner's to do, not an agent's: merging, releasing, deleting and force-pushing stay with them. Say that it is ready instead"
  manager_tab "$name" "$tab"
  [ "$M_ASLEEP" != true ] || die "$name is asleep, and is not woken for this. Its owner wakes it: rex-sandbox wake $name"
  [ "$M_STAGE" != working ] || [ -n "$queue" ] || die "the agent of $name is at work. Wait for it, or add --queue for what cannot wait"
  mkdir -p "$MG"
  # The same thing told three times over, and it is still so: more of it will not help.
  stuck=$(jq -s --arg k "$name $M_WIN" --arg a "$M_SAY" '[.[] | select(.key == $k)] | .[-3:] | length == 3 and all(.[]; .about == $a)' "$MG/log.jsonl" 2>/dev/null)
  [ "$stuck" != true ] || die "$name was told three times while it said \"$M_SAY\", and it still does. This one is your owner's now: say so, and stop"
  "$REX" --autostart=false send --submit -s "$M_SID" -b "$M_BLOCK" -- "$text" >/dev/null 2>&1 || die "Rex could not send it to $name"
  jq -cn --arg k "$name $M_WIN" --arg n "$name" --arg a "$M_SAY" --arg t "$text" --argjson at "$(date +%s)" \
    '{at: $at, key: $k, name: $n, about: $a, text: $t}' >>"$MG/log.jsonl"
  echo "told $name. See that it took it: rex-sandbox look $name${tab:+ $tab}"
}

cmd_look() {
  need jq
  [ $# -ge 1 ] && [ $# -le 2 ] || die "usage: rex-sandbox look <name> [tab]"
  manager_tab "$1" "${2:-}"
  [ "$M_ASLEEP" != true ] || die "$1 is asleep. It last said: $M_SAY"
  "$REX" --autostart=false capture -s "$M_SID" -b "$M_BLOCK" --trim 2>/dev/null | tail -n 40
}

# What is news goes to the manager, in one message. Nothing new, nothing sent. Not more often than once a minute, and
# not while it answers: what was not told stays news. Your instructions, when you changed them, go at once.
# One at a time: the round of the stages, and the one that an edit of your instructions starts.
manager_round() {
  mkdir -p "$MG"
  [ -z "$(find "$MG/lock" -maxdepth 0 -mmin +2 2>/dev/null)" ] || rm -f "$MG/lock"
  (set -C; : >"$MG/lock") 2>/dev/null || return 0
  (manager_round_do)
  rm -f "$MG/lock"
}
manager_round_do() {
  local seen news sum="" changed=false role="" msg now sid="" block="" view="" state pid board
  [ -e "$MG/on" ] && [ -s "$ST/board.json" ] || return 0
  # Its tab was closed: it is opened again, as the board's is. The agent in it is a new one, so it is told what it is and
  # all that needs someone, but by the next round: one that only just started would lose what is typed to it.
  if [ ! -e "$MG/dry" ]; then
    read -r sid block view <"$MG/tab" 2>/dev/null
    if [ -z "$sid" ] || ! manager_alive "$sid" "$block"; then
      rm -f "$MG/sum" "$MG/seen.json"
      manager_open
      return 0
    fi
    # Its tab is there, but the computer was restarted and a shell is in it: the agent goes on where it was, and is told
    # the news by the next round. One whose conversation is not known is a new one.
    pid=$(pane_pid "$sid" "$block")
    if pane_bare "$pid"; then
      [ -n "$(manager_resume)" ] || rm -f "$MG/sum" "$MG/seen.json"
      manager_open
      return 0
    fi
    manager_note "$pid"
    if ! manager_alive "$sid" "${view:-none}" || pane_bare "$(pane_pid "$sid" "$view")"; then manager_open; fi
  fi
  # Read once: a round of the stages can write a new one meanwhile, and what only that one says would be taken for told.
  board=$(cat "$ST/board.json")
  seen=$(cat "$MG/seen.json" 2>/dev/null)
  [ -n "$seen" ] || seen='{}'
  news=$(jq -c --argjson seen "$seen" "$(manager_rules) news(\$seen)" <<<"$board") || return 1
  [ ! -f "$MG/instructions.md" ] || sum=$(cksum <"$MG/instructions.md")
  [ -f "$MG/sum" ] || role=$(manager_role)
  [ "$sum" = "$(cat "$MG/sum" 2>/dev/null)" ] && [ -f "$MG/sum" ] || changed=true
  if [ "$news" = '[]' ] && [ "$changed" = false ]; then
    jq -c "$(manager_rules) seen" <<<"$board" | put_file "$MG/seen.json"
    return 0
  fi
  now=$(date +%s)
  [ "$changed" = true ] || [ $((now - $(file_time "$MG/woke"))) -ge "$MANAGER_EVERY" ] || return 0
  msg=$(jq -rn --argjson news "$news" --arg rules "$(cat "$MG/instructions.md" 2>/dev/null)" --argjson changed "$changed" --arg role "$role" \
    "$(manager_rules) message(\$news; \$rules; \$changed; \$role)") || return 1
  if [ -e "$MG/dry" ]; then
    printf -- '---- %s\n%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$msg" >>"$MG/outbox"
  else
    state=$(api block.method "$(jq -cn --arg s "$sid" --arg b "$block" '{session_id: $s, block_id: $b, method: "program_status"}')" | jq -r '[.records[]? | select((.id // "") == "")][0].state // empty')
    [ "$state" != working ] || return 0
    "$REX" --autostart=false send --submit -s "$sid" -b "$block" -- "$msg" >/dev/null 2>&1 || return 1
  fi
  jq -c "$(manager_rules) seen" <<<"$board" | put_file "$MG/seen.json"
  printf '%s' "$sum" >"$MG/sum"
  : >"$MG/woke"
}

# Which conversation the agent is in. jcode writes that down for each of its windows, by the number of the process.
manager_note() { # pid
  local id="" p
  [ -n "$1" ] || return 0
  # (On a Mac a terminal's program runs under "login", and that is what Rex says is in front. The agent is its child.)
  for p in "$1" $(pgrep -P "$1" 2>/dev/null); do
    id=$(cat "${JCODE_HOME:-$HOME/.jcode}/client_sessions/$p" 2>/dev/null) && break
  done
  [[ $id =~ ^session_[A-Za-z0-9_-]+$ ]] || return 0
  [ "$id" = "$(cat "$MG/session" 2>/dev/null)" ] || printf '%s\n' "$id" | put_file "$MG/session"
}
# What the agent is started with to go on in its conversation. Nothing, when there is none or it is not known how.
manager_resume() {
  local agent=${REX_SANDBOX_MANAGER_AGENT:-jcode} id
  agent=${agent%% *}
  case "${agent##*/}" in
    jcode) id=$(cat "$MG/session" 2>/dev/null) && [ -n "$id" ] && echo "--resume $id" ;;
    # (The last one of its folder, which is the manager's own. It has one once it was told something.)
    claude) [ ! -f "$MG/sum" ] || echo "--continue" ;;
  esac
}
# In the shell that a restart left in its tab.
manager_agent() {
  local more
  more=$(manager_resume)
  # Tried once: when that conversation is gone the tab closes, and the next round opens one with a new agent.
  rm -f "$MG/session"
  cd "$MG" || return 1
  export PATH="$ROOT/bin:$PATH" REX_SANDBOX_HOME="$STATE"
  # shellcheck disable=SC2086 # the agent's command and its arguments, a word each
  exec ${REX_SANDBOX_MANAGER_AGENT:-jcode} $more
}

# Its tab: your instructions in a pane above, the agent below, beside the board in the session Sandboxes. One that is open
# somewhere else is moved there, and what runs in it goes on. The agent starts in the folder of its instructions, with this
# rex-sandbox before any other and the settings folder of this one, so that "rex-sandbox tell" is the one that wrote its role.
manager_open() {
  local sid="" block="" view="" got home win
  [ ! -s "$MG/tab" ] || read -r sid block view <"$MG/tab"
  home=$(jq -r '.heads.board // empty' "$ST/shown.json" 2>/dev/null)
  if [ -n "$home" ] && [ -n "$sid" ] && [ "$home" != "$sid" ] && manager_alive "$sid" "$block"; then
    win=$(api_s session.list_blocks "$sid" | jq -r --arg b "$block" '.blocks[]? | select(.block_id == $b) | .window_id // empty')
    [ -z "$win" ] || ! api session.transfer_window "$(jq -cn --arg s "$sid" --arg w "$win" --arg t "$home" '{session_id: $s, window_id: $w, to_session_id: $t}')" >/dev/null || sid=$home
  fi
  if [ -z "$sid" ] || ! manager_alive "$sid" "$block"; then
    view=""
    sid=$(api session.list | jq -r --arg h "$home" '[.sessions[]? | select(.session_id == $h)][0].session_id // empty')
    [ -n "$sid" ] || sid=$(api session.create '{"label": "Manager"}' | jq -r '.session_id // empty')
    [ -n "$sid" ] || die "Rex made no session for the manager"
    got=$(api session.new_window "$(jq -cn --arg s "$sid" --arg f "$SHELL_FLAVOR" --arg d "$MG" --arg p "$ROOT/bin" --arg h "$STATE" --arg a "${REX_SANDBOX_MANAGER_AGENT:-jcode}" \
      '{session_id: $s, focus: false, window_label: "Manager", layout: {block: {flavor: $f, label: "Manager",
        options: {cwd: $d, command: ["/bin/sh", "-c", "PATH=\"$1:$PATH\" REX_SANDBOX_HOME=$2; export PATH REX_SANDBOX_HOME; exec $3", "manager", $p, $h, $a]}}}}')")
    block=$(jq -r '.block_ids[0] // empty' <<<"$got")
    [ -n "$block" ] || die "Rex opened no tab for the manager"
  fi
  if pane_bare "$(pane_pid "$sid" "$block")"; then pane_start "$sid" "$block" manager --agent; fi
  if [ -n "$view" ] && manager_alive "$sid" "$view"; then
    ! pane_bare "$(pane_pid "$sid" "$view")" || pane_start "$sid" "$view" manager --show
  else
    view=$("$REX" --autostart=false split -s "$sid" -b "$block" --split=above --ratio 25 --focus=false --shell none --label Instructions --json \
      -- env "REX_SANDBOX_HOME=$STATE" "$SELF" manager --show 2>/dev/null | jq -r '.block_ids[0] // .block_id // empty')
  fi
  printf '%s %s %s\n' "$sid" "$block" "$view" >"$MG/tab"
}

# Your instructions, in the pane above the manager. Drawn again when the file changes. It ends when the manager is off.
manager_show() {
  local f=$MG/instructions.md drawn="" is key t0 quick=0 cols
  trap 'printf "\033[?25h"' EXIT
  while [ -e "$MG/on" ]; do
    cols=$(stty size 2>/dev/null)
    cols=${cols#* }
    [ "${cols:-0}" -gt 0 ] 2>/dev/null || cols=100
    is="$(file_time "$f") $cols"
    if [ "$is" != "$drawn" ]; then
      drawn=$is
      printf '\033]0;Instructions\007\033[?25l\033[H\033[2J\033[3J\033[1;33m  MANAGER INSTRUCTIONS\033[0m\033[2m · press e to edit · the manager reads them at once\033[0m\n\n'
      if [ -s "$f" ]; then sed 's/^/  /' "$f" | cut -c1-"$cols"; else printf '  \033[2m(nothing yet: press e, and say how you want to be helped)\033[0m\n'; fi
    fi
    key=""
    # (As on the board: bash 3.2 answers 1 both to no key in a second and to no terminal, the second at once.)
    t0=$SECONDS
    if IFS= read -rsn1 -t 1 key; then quick=0
    elif [ "$SECONDS" != "$t0" ]; then quick=0
    else quick=$((quick + 1)); [ "$quick" -lt 5 ] || return 0; fi
    case "$key" in
      e | E)
        printf '\033[?25h'
        "${VISUAL:-${EDITOR:-nano}}" "$f"
        drawn=""
        ("$SELF" manager --round </dev/null >/dev/null 2>&1 &)
        ;;
    esac
  done
}

cmd_manager() {
  need jq
  case "${1:-}" in
    --round) manager_round ;;
    --show) manager_show ;;
    --agent) manager_agent ;;
    on)
      [ -e "$ST/on" ] || die "the manager is told what the board sees. Turn that on first: rex-sandbox stages on"
      mkdir -p "$MG"
      [ -f "$MG/instructions.md" ] || cat >"$MG/instructions.md" <<'EOF'
Keep everything moving so I don't have to chase it.

- If CI fails on a pull request, tell the agent that works on it to look into it and fix it.
- If an agent stopped and its work is not finished, tell it to go on.
- If an agent asks something you can answer from the board or the code, answer it. Leave the rest to me.
- When a pull request is ready for me, say so in one line.
EOF
      manager_role >"$MG/AGENTS.md" && cp "$MG/AGENTS.md" "$MG/CLAUDE.md"
      # From the start: it is told what it is, and all of the board that needs someone.
      rm -f "$MG/sum" "$MG/seen.json" "$MG/dry"
      : >"$MG/on"
      if [ "${2:-}" = --dry ]; then
        : >"$MG/dry"
        echo "the manager is on, dry: what it would be told is written to $MG/outbox"
      else
        use_rex || die "the manager needs Rex"
        manager_open
        echo "the manager is on. Your instructions: $MG/instructions.md"
      fi
      ;;
    off)
      rm -f "$MG/on" "$MG/dry"
      echo "the manager is off. Your instructions and its conversation are kept"
      ;;
    "")
      if [ -e "$MG/on" ]; then echo "the manager is on$([ ! -e "$MG/dry" ] || echo ", dry"). Your instructions: $MG/instructions.md"; else echo "the manager is off"; fi
      [ ! -s "$MG/log.jsonl" ] || tail -n 5 "$MG/log.jsonl" | jq -r '"  \(.at | strftime("%H:%M")) UTC  told \(.name): \(.text | gsub("\\s+"; " ") | .[:90])"'
      ;;
    *) die "usage: rex-sandbox manager [on [--dry]|off]" ;;
  esac
}
