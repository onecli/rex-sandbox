#!/bin/bash
# Two reasons to stay awake that no terminal shows. The watcher reads this file (. activity.sh) and calls
# "hold <now> <last busy>" at every round. It sets HOLD to why the sandbox should stay awake, or to nothing.
#
#   command   a program is in front in a terminal and says nothing, such as tests that wait for a server: for
#             QUIET_AFTER seconds after the last sign of life. An agent that waits for you is not one, nor is a
#             shell. What is in front was noted by remember.sh a moment ago ($C/open)
#   visit     somebody uses a demo through its link (boat host <port> --localhost): for VISIT_AFTER seconds after
#             the last visit. Boat relays the link from the machine's own address to the app on localhost, so a
#             connection to that address is a visitor, and the app's own calls, on localhost, are not
#
# A page left open can ask for news for ever. So traffic that is only more of the same (no more than twice the most
# of the last three minutes) counts for STEADY_AFTER seconds after the last that was not.
QUIET_AFTER=${QUIET_AFTER:-1800}
VISIT_AFTER=${VISIT_AFTER:-600}
STEADY_AFTER=${STEADY_AFTER:-1800}

quiet_command() {
  local block since dir kind what name now
  now=$(cat "${BOOT_ID:-/proc/sys/kernel/random/boot_id}" 2>/dev/null)
  while IFS=$'\037' read -r block since dir kind what _; do
    [ "$kind" = run ] && [ "$since" = "$now" ] || continue
    name=${what%% *}
    # Agents that remember.sh does not open again. In front and silent, they wait for you too.
    case "${name##*/}" in aider | amp | copilot | crush | droid | gemini | goose | kimi | vibe) continue ;; esac
    printf '%s' "${name##*/}"
    return 0
  done 2>/dev/null <"$C/open"
  return 1
}

# Bytes that came in over the links since the last round, and 1000 for each new connection. In TRAFFIC.
declare -A SEEN
TRAFFIC=0
link_traffic() {
  local at ports here state peer rest key n
  local -A next=()
  TRAFFIC=0
  at=$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')
  [ -n "$at" ] || return 0
  # Ports that listen on that very address and on localhost: Boat's relay, and the app behind it.
  ports=$(ss -ltnH 2>/dev/null | awk -v at="$at" '{ p = $4; sub(/.*:/, "", p); a = substr($4, 1, length($4) - length(p) - 1) }
    a == at { out[p] = 1 } a == "127.0.0.1" || a == "[::1]" { app[p] = 1 } END { for (p in out) if (p in app) printf " %s ", p }')
  if [ -n "$ports" ]; then
    while read -r state _ _ here peer rest; do
      [ "$state" != LISTEN ] && [ "${here%:*}" = "$at" ] || continue
      case "$ports" in *" ${here##*:} "*) ;; *) continue ;; esac
      key="$here $peer"
      n=0
      [[ $rest =~ bytes_received:([0-9]+) ]] && n=${BASH_REMATCH[1]}
      if [ -z "${SEEN[$key]+x}" ]; then TRAFFIC=$((TRAFFIC + 1000 + n))
      elif [ "$n" -gt "${SEEN[$key]}" ]; then TRAFFIC=$((TRAFFIC + n - SEEN[$key])); fi
      # A connection that is closing has no count any more. It is not a new one.
      [ "$n" -ge "${SEEN[$key]:-0}" ] || n=${SEEN[$key]}
      next[$key]=$n
    done <<<"$(ss -tnaiOH 2>/dev/null)"
  fi
  SEEN=()
  for key in "${!next[@]}"; do SEEN[$key]=${next[$key]}; done
}

RECENT=(0 0 0 0 0 0 0 0 0)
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
