#!/bin/bash
# Who uses a demo through its Boat link (boat host <port> --localhost). Boat relays the link from the machine's own
# address to the app on localhost, so a connection to that address is a visitor, and the app's own calls, on localhost,
# are not. The watcher reads this file beside sandbox/activity.sh, which calls link_traffic at every round.

# Bytes that came in over the links since the last round, and 1000 for each new connection. In TRAFFIC.
declare -A SEEN
TRAFFIC=0
link_traffic() {
  local at ports here state peer rest key n old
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
      n=0
      if [[ $ports == *" ${here##*:} "* ]]; then
        key="${here##*:} $peer"
        [[ $rest =~ bytes_received:([0-9]+) ]] && n=${BASH_REMATCH[1]}
      elif [ "${peer%:*}" = "$at" ] && [[ $ports == *" ${peer##*:} "* ]]; then
        # Boat hands a visitor over from this machine too, so the other end is here as well. Whichever end closes
        # first stays listed for a minute, the other one is gone at once: a short visit shows on one of them.
        key="${peer##*:} $here"
      else
        continue
      fi
      old=${next[$key]-${SEEN[$key]-new}}
      if [ "$old" = new ]; then TRAFFIC=$((TRAFFIC + 1000 + n))
      elif [ "$n" -gt "$old" ]; then TRAFFIC=$((TRAFFIC + n - old))
      # A connection that is closing has no count any more. It is not a new one.
      else n=$old; fi
      next[$key]=$n
    done <<<"$(ss -tnaiOH 2>/dev/null)"
  fi
  SEEN=()
  for key in "${!next[@]}"; do SEEN[$key]=${next[$key]}; done
}
