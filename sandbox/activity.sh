#!/bin/bash
# What keeps a sandbox awake besides a busy CPU. The watcher reads this file (. activity.sh).
#
# What its terminals show. The watcher calls "look_at_terminals <seconds>" in place of its sleep, which looks at
# each terminal once a second, and then "terminals_busy <seconds>":
#
#   terminal  one was written or read in the round. One with an agent in front needs more than that. An agent that
#             waits for you still draws its screen every few seconds and hears from the terminal about once a
#             minute, and one at work draws all the time. So for an agent: written in half of the seconds or more,
#             or read in three of them or more, which is you typing
#
# What no terminal shows. The watcher calls "hold <now> <last busy>" at every round. It sets HOLD to why the sandbox
# should stay awake, or to nothing:
#
#   command   a program is in front in a terminal and says nothing, such as tests that wait for a server: for
#             QUIET_AFTER seconds after the last sign of life. An agent that waits for you is not one, nor is a
#             shell. What is in front was noted by remember.sh a moment ago ($C/open)
#   visit     somebody uses a demo through its link: for VISIT_AFTER seconds after the last visit
#   job       an agent ended its turn and waits for a job of its own that wakes it when it ends, such as a watch
#             on a build: for QUIET_AFTER seconds after the last sign of life, what the job says included
#
# A page left open can ask for news for ever. So traffic that is only more of the same (no more than twice the most
# of the time that a visit counts) counts for STEADY_AFTER seconds after the last that was not.
QUIET_AFTER=${QUIET_AFTER:-1800}
VISIT_AFTER=${VISIT_AFTER:-600}
STEADY_AFTER=${STEADY_AFTER:-1800}
# An agent's screen, as measured with jcode. While it waited for somebody it was written in 0 to 14 of 40 seconds and
# read in 0 or 1 of them, for a second at a time. While it worked it was written in 38 to 40.
AGENT_DRAWS=${AGENT_DRAWS:-50} # percent of a round's seconds
AGENT_TYPED=${AGENT_TYPED:-3}  # seconds of a round
PTS=${PTS:-/dev/pts}
JOBS=${JOBS:-/tmp/jcode-bg-tasks}
PROC=${PROC:-/proc}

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

# Whether an agent is in front in a terminal: those remember.sh opens again, by its own test, and those it does not,
# by the name of the command.
agent_in_front() { # pts/N
  ps -t "$1" -o stat=,comm=,args= 2>/dev/null | awk '
    $1 !~ /\+/ { next }
    { n = split($3, part, "/") }
    $2 ~ /^(claude|jcode|codex|opencode|pi)$/ { found = 1 }
    part[n] ~ /^(cursor-agent|aider|amp|copilot|crush|droid|gemini|goose|kimi|vibe)$/ { found = 1 }
    END { exit !found }'
}

terminals_busy() { # seconds
  local p w r
  for p in "${!SEEN_W[@]}"; do
    w=${WROTE[$p]:-0} r=${READ[$p]:-0}
    [ $((w + r)) -gt 0 ] || continue
    if agent_in_front "pts/${p##*/}"; then
      [ $((w * 100)) -ge $((AGENT_DRAWS * $1)) ] || [ "$r" -ge "$AGENT_TYPED" ] || continue
    fi
    return 0
  done
  return 1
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

# jcode notes each job it runs in the background in a file of its own, with whether its end wakes the agent, and
# what the job says in a file beside it. A job whose jcode is gone is nobody's.
agent_job() { # now last-busy
  local note f owner t last=$2 any=""
  while IFS= read -r note; do
    owner=$(jq -r 'select(.status == "running" and .wake == true) | .owner_pid // empty' "$note" 2>/dev/null)
    [ -n "$owner" ] && [ -d "$PROC/$owner" ] || continue
    any=1
    for f in "$note" "${note%.status.json}.output"; do
      t=$(stat -c %Y "$f" 2>/dev/null) || continue
      [ "$t" -le "$last" ] || last=$t
    done
  done < <(grep -ls '"status": *"running"' "$JOBS"/*.status.json 2>/dev/null)
  [ -n "$any" ] && [ $(($1 - last)) -lt "$QUIET_AFTER" ]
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
  elif [ $(($1 - $2)) -lt "$QUIET_AFTER" ] && HOLD=$(quiet_command); then
    HOLD="command:$HOLD"
  elif agent_job "$1" "$2"; then
    HOLD="job"
  else
    HOLD=""
  fi
}
