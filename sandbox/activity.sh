#!/bin/bash
# What keeps a sandbox awake besides a busy CPU. The watcher reads this file (. activity.sh).
#
# What is at work. The watcher calls "look_at_terminals <seconds>" in place of its sleep, which looks at each
# terminal once a second, and then "at_work <seconds> <now>". It sets BUSY_WHY to why, or to nothing:
#
#   terminal  one was written or read in the round. With jcode in front, what it draws says nothing: it draws its
#             screen every few seconds while it waits for you too, and no more often while it works in a tab you
#             do not look at. So there only you count, typing: read in AGENT_TYPED seconds of the round or more.
#             (The terminal itself answers a waiting agent about once a minute, for a second at a time.)
#   turn      a turn of a jcode conversation runs: the model is answering, or a tool runs. jcode keeps a list of the
#             conversations in a turn, and one that keeps none is judged by its journal of each conversation. For
#             QUIET_AFTER seconds after the last sign of life, a job's words included
#   job       a turn is over and its agent waits for a job of its own that wakes it at its end, such as a watch on
#             a build. For QUIET_AFTER seconds after the job's last word
#   later     a turn is over and its agent has set itself a wake within the next QUIET_AFTER seconds
#
# What no terminal shows. The watcher calls "hold <now> <last busy>" at every round. It sets HOLD to why the sandbox
# should stay awake, or to nothing:
#
#   command   a program is in front in a terminal and says nothing, such as tests that wait for a server: for
#             QUIET_AFTER seconds after the last sign of life. An agent that waits for you is not one, nor is a
#             shell. What is in front was noted by remember.sh a moment ago ($C/open)
#   visit     somebody uses a demo through its link: for VISIT_AFTER seconds after the last visit
#
# A page left open can ask for news for ever. So traffic that is only more of the same (no more than twice the most
# of the time that a visit counts) counts for STEADY_AFTER seconds after the last that was not.
QUIET_AFTER=${QUIET_AFTER:-1800}
VISIT_AFTER=${VISIT_AFTER:-600}
STEADY_AFTER=${STEADY_AFTER:-1800}
AGENT_TYPED=${AGENT_TYPED:-3}
PTS=${PTS:-/dev/pts}
PROC=${PROC:-/proc}
# Where jcode keeps its records: who is in which terminal, the conversations that are open and those in a turn, a
# journal of each conversation, the wakes it has set for later, and a note of each job it runs in the background.
JCODE=${JCODE:-$HOME/.jcode}
JOBS=${JOBS:-/tmp/jcode-bg-tasks}

# When each terminal was last written and read, and in how many seconds of the round that changed.
declare -gA SEEN_W=() SEEN_R=() WROTE=() READ=()
look_at_terminals() { # seconds
  local i p r w
  WROTE=() READ=()
  for p in "${!SEEN_W[@]}"; do [ -e "$p" ] || unset "SEEN_W[$p]" "SEEN_R[$p]"; done
  for ((i = 0; i < $1; i++)); do
    sleep 1 || return 1
    while read -r p r w; do
      [ -n "$w" ] || continue
      if [ -n "${SEEN_W[$p]:-}" ]; then
        [ "$w" = "${SEEN_W[$p]}" ] || WROTE[$p]=$((${WROTE[$p]:-0} + 1))
        [ "$r" = "${SEEN_R[$p]}" ] || READ[$p]=$((${READ[$p]:-0} + 1))
      fi
      SEEN_W[$p]=$w SEEN_R[$p]=$r
    done < <(stat -c '%n %X %Y' "$PTS"/[0-9]* 2>/dev/null)
  done
}

# Whether jcode is in front in a terminal and its records are there to say whether it works: its list of the
# conversations in a turn, or else the journal of this one. Without them it is judged like any other program, by
# what its terminal shows. (A conversation that has not had a turn yet has no journal.)
jcode_in_front() { # pts/N
  local pid id
  pid=$(ps -t "$1" -o pid=,stat=,comm= 2>/dev/null | awk '$2 ~ /\+/ && $3 == "jcode" { print $1; exit }')
  [ -n "$pid" ] || return 1
  id=$(head -1 "$JCODE/client_sessions/$pid" 2>/dev/null)
  [[ $id =~ ^[A-Za-z0-9_-]+$ ]] || return 1
  [ -d "$JCODE/streaming_pids" ] || [ -f "$JCODE/sessions/$id.journal.jsonl" ]
}

# Whether the last turn of a conversation is over: the last message in its journal is the agent's and asks for no
# tool. The journal is read again only when it has changed. One that cannot be read is not over.
declare -gA TURN_AT=() TURN_OVER=()
turn_over() { # journal
  local at
  at=$(stat -c '%Y %s' "$1" 2>/dev/null) || return 1
  if [ "${TURN_AT[$1]:-}" != "$at" ]; then
    TURN_AT[$1]=$at TURN_OVER[$1]=no
    tail -n 5 "$1" 2>/dev/null | jq -es '[.[] | (.append_messages // [])[]]
      | length > 0 and (last | .role == "assistant" and ((.content // []) | map(.type) | index("tool_use") | not))' \
      >/dev/null 2>&1 && TURN_OVER[$1]=yes
  fi
  [ "${TURN_OVER[$1]}" = yes ]
}

# What jcode's own records say of its agents, with or without a terminal.
#   A turn that runs. jcode keeps a file for each conversation in a turn, from the turn's start to its end
#   ($JCODE/streaming_pids), with the number of the jcode that runs it. A jcode that keeps no such list is judged by
#   its journals: of the conversations that are open, and of those in a terminal.
#   A job that is running. One that wakes nobody keeps nothing awake by itself (a demo started in the background is
#   one), but what it says is a sign of life for the turn of its own conversation, which may be waiting for it. A
#   job that wakes its agent counts by what it says itself, not by what another job says.
#   A wake set for later (jcode's queue of them).
# A turn and a job count while their jcode is alive.
jcode_at_work() { # now
  local f id pid wake of j t life=0 said woke=0 turns=" " waking=""
  if [ -d "$JCODE/streaming_pids" ]; then
    for f in "$JCODE"/streaming_pids/*; do
      pid=$(head -1 "$f" 2>/dev/null)
      [[ $pid =~ ^[0-9]+$ ]] && [ -d "$PROC/$pid" ] || continue
      turns="$turns${f##*/} "
      for j in "$f" "$JCODE/sessions/${f##*/}.journal.jsonl"; do
        t=$(stat -c %Y "$j" 2>/dev/null) || continue
        [ "$t" -le "$life" ] || life=$t
      done
    done
  else
    for f in "$JCODE"/active_pids/* "$JCODE"/client_sessions/*; do
      case "$f" in
        */active_pids/*) id=${f##*/} pid=$(head -1 "$f" 2>/dev/null) ;;
        *) pid=${f##*/} id="" ;;
      esac
      [[ $pid =~ ^[0-9]+$ ]] && [ -d "$PROC/$pid" ] || continue
      [ -n "$id" ] || id=$(head -1 "$f" 2>/dev/null)
      [[ $id =~ ^[A-Za-z0-9_-]+$ ]] || continue
      j=$JCODE/sessions/$id.journal.jsonl
      [ -f "$j" ] || continue
      ! turn_over "$j" || continue
      turns="$turns$id "
      t=${TURN_AT[$j]%% *}
      [ "${t:-0}" -le "$life" ] || life=$t
    done
  fi
  while IFS= read -r f; do
    pid="" wake="" of="" said=0
    read -r pid wake of < <(jq -r 'select(.status == "running") | "\(.owner_pid // "-") \(.wake // false) \(.session_id // "-")"' "$f" 2>/dev/null)
    [[ $pid =~ ^[0-9]+$ ]] && [ -d "$PROC/$pid" ] || continue
    for j in "$f" "${f%.status.json}.output"; do
      t=$(stat -c %Y "$j" 2>/dev/null) || continue
      [ "$t" -le "$said" ] || said=$t
    done
    if [ "$wake" = true ]; then
      waking=1
      [ "$said" -le "$woke" ] || woke=$said
    fi
    case "$turns" in *" $of "*) [ "$said" -le "$life" ] || life=$said ;; esac
  done < <(grep -ls '"status": *"running"' "$JOBS"/*.status.json 2>/dev/null)
  if [ "$turns" != " " ] && [ $(($1 - life)) -lt "$QUIET_AFTER" ]; then
    BUSY_WHY=turn
  elif [ -n "$waking" ] && [ $(($1 - woke)) -lt "$QUIET_AFTER" ]; then
    BUSY_WHY=job
  elif jq -e --argjson now "$1" --argjson within "$QUIET_AFTER" 'any(.[]?; (try (.scheduled_for | sub("\\.[0-9]+"; "")
      | fromdateiso8601) catch 0) | . > $now and . <= $now + $within)' "$JCODE/ambient/queue.json" >/dev/null 2>&1; then
    BUSY_WHY=later
  else
    return 1
  fi
}

BUSY_WHY=""
# shellcheck disable=SC2034 # BUSY_WHY is the watcher's to read
at_work() { # seconds now
  local p w r
  BUSY_WHY=""
  for p in "${!SEEN_W[@]}"; do
    w=${WROTE[$p]:-0} r=${READ[$p]:-0}
    [ $((w + r)) -gt 0 ] || continue
    if jcode_in_front "pts/${p##*/}"; then [ "$r" -ge "$AGENT_TYPED" ] || continue; fi
    BUSY_WHY=terminal
    return 0
  done
  jcode_at_work "$2"
}

quiet_command() {
  local since kind what name now a waits
  now=$(cat "${BOOT_ID:-/proc/sys/kernel/random/boot_id}" 2>/dev/null)
  while IFS=$'\037' read -r _ since _ kind what _; do
    [ "$kind" = run ] && [ "$since" = "$now" ] || continue
    name=${what%% *}
    # Agents that remember.sh does not open again. In front and silent, they wait for you too.
    case "${name##*/}" in aider | amp | copilot | crush | droid | gemini | goose | kimi | vibe) continue ;; esac
    # A shell in a shell waits for you, unless it runs something: a script, -c, or -s (a script from its input).
    case "${name##*/}" in
      bash | -bash | sh | -sh | dash | zsh | -zsh | fish | -fish)
        waits=1
        for a in ${what#"$name"}; do case "$a" in -c | -s | -[!-]*[cs]) waits="" ;; -*) ;; *) waits="" ;; esac; done
        [ -z "$waits" ] || continue
        ;;
    esac
    printf '%s' "${name##*/}"
    return 0
  done 2>/dev/null <"$C/open"
  return 1
}

# What came in over the links of demos since the last round, in TRAFFIC. How a link reaches the app is the provider's
# own way, so the provider says it (visits.sh in its folder). One that does not has no visits.
TRAFFIC=0
[ "$(type -t link_traffic)" = function ] || link_traffic() { TRAFFIC=0; }

# The rounds (20 seconds each) in which a visit counts. A page that asks less often than that holds nothing.
RECENT=()
for ((i = 0; i <= VISIT_AFTER / 20 + 3; i++)); do RECENT+=(0); done
visit_at=0
person_at=0
HOLD=""
hold() { # now last-busy
  local most=0 n
  HOLD=""
  link_traffic
  if [ "$TRAFFIC" -gt 0 ]; then
    for n in "${RECENT[@]}"; do [ "$n" -le "$most" ] || most=$n; done
    visit_at=$1
    [ "$TRAFFIC" -le $((2 * most + 1500)) ] && [ "$most" -gt 0 ] || person_at=$1
  fi
  RECENT=("${RECENT[@]:1}" "$TRAFFIC")
  if [ $(($1 - visit_at)) -lt "$VISIT_AFTER" ] && [ $(($1 - person_at)) -lt "$STEADY_AFTER" ]; then
    HOLD="visit"
  elif [ $(($1 - $2)) -lt "$QUIET_AFTER" ]; then
    HOLD=$(quiet_command) && HOLD="command:$HOLD"
  fi
}
