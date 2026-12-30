#!/bin/bash
# stages.sh: "rex-sandbox stages", read by bin/rex-sandbox when it is asked for. Where the work of each sandbox stands,
# in the Rex sidebar: a heading for each stage, the sandboxes under it, and on each agent's tab what it is up to.
#
#   stages          print it, change nothing
#   stages on       show it in the sidebar, and keep it so (the tabs helper runs a round every 20 seconds)
#   stages off      put the order and the names of the tabs back, and take the headings and the board away
#   stages --round  one round of "on"
#   stages --board  the table that the board's tab shows
#
# The rules are in stages.jq, and what is read in a sandbox in sandbox/agents.sh. Nothing here wakes a sandbox: one
# that sleeps is shown as it was last seen. Nothing here closes a session that it did not make, or renames one:
# rex-sandbox finds a sandbox's session by its name. A tab that you named yourself keeps your name.
ST=$STATE/stages
SHELL_FLAVOR=com.superlogical.terminal.shell
stage_head() {
  case "$1" in
    needs) echo "🟠 NEEDS YOU" ;;
    working) echo "🔵 WORKING" ;;
    waiting) echo "⚪ WAITING" ;;
    done) echo "🟢 DONE" ;;
    *) echo "⚫ NOT KNOWN" ;;
  esac
}
api() { "$REX" --autostart=false api call "$@" 2>/dev/null; }
api_s() { api "$1" "$(jq -cn --arg s "$2" '{session_id: $s}')"; }
rules() { cat "$ROOT/bin/stages.jq"; }
# Written whole or not at all, for the board reads while a round writes.
put_file() { cat >"$1.new" && [ -s "$1.new" ] && mv "$1.new" "$1"; }

# The pull requests of the branches checked out in a sandbox, asked of GitHub. No answer is not "none": what was last
# known stands. A trunk is nobody's work.
stage_pulls() { # name me repos.json
  local name=$1 me=$2 repo branch dir got known
  known=$(cat "$ST/$name.prs" 2>/dev/null)
  while IFS=$'\037' read -r repo branch dir; do
    case "$branch" in "" | main | master) continue ;; esac
    if got=$(gh pr list -R "$repo" --head "$branch" --state all --limit 1 \
      --json number,url,state,isDraft,reviewDecision,reviewRequests,statusCheckRollup,commits 2>/dev/null) && [ -n "$got" ]; then
      printf '%s' "$got" | jq -c --arg me "$me" --arg r "$repo" --arg b "$branch" --arg d "$dir" "$(rules) pulls(\$me; \$r; \$b; \$d)"
    else
      printf '%s' "${known:-[]}" | jq -c --arg r "$repo" --arg b "$branch" '[.[] | select(.of == [$r, $b])]'
    fi
  done <<EOF | jq -cs 'add // [] | unique_by(.url) | sort_by(-.number)'
$(jq -r '.repos[]? | join("\u001f")' <<<"$3")
EOF
}

# One sandbox, looked at: a line of what stages.jq's "box" answers.
stage_look() { # name awake|asleep me session
  local name=$1 awake=false me=$3 sid=$4 seen="" blocks='[]' status='{}' b prs='[]' out
  [ "$2" != awake ] || awake=true
  [ -z "$sid" ] || blocks=$(api_s session.list_blocks "$sid" | jq -c '.blocks // []')
  if [ "$awake" = true ]; then
    seen=$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$name.rex-sandbox" 'bash -s' <"$ROOT/sandbox/agents.sh" 2>/dev/null)
    status=$(for b in $(jq -r '.[] | select(.host and .window_id and (.availability | not)) | .block_id' <<<"${blocks:-[]}"); do
      api block.method "$(jq -cn --arg s "$sid" --arg b "$b" '{session_id: $s, block_id: $b, method: "program_status"}')" |
        jq -c --arg b "$b" '{key: $b, value: .}'
    done | jq -cs 'from_entries')
  fi
  # No answer from a sandbox that is awake: as it was, too.
  [ -n "$seen" ] || seen=$(cat "$ST/$name.seen" 2>/dev/null)
  if [ -n "$seen" ] && command -v gh >/dev/null 2>&1; then
    prs=$(stage_pulls "$name" "$me" "$seen")
    printf '%s' "${prs:-[]}" | put_file "$ST/$name.prs"
  fi
  out=$(jq -cn --arg name "$name" --argjson awake "$awake" --argjson blocks "${blocks:-[]}" --argjson status "${status:-{\}}" \
    --argjson seen "${seen:-null}" --argjson prs "${prs:-[]}" \
    "$(rules) {name: \$name, awake: \$awake, blocks: \$blocks, status: \$status, seen: \$seen, prs: \$prs} | box") || return 1
  jq -ce '.seen // empty' <<<"$out" | put_file "$ST/$name.seen"
  jq -c --arg sid "$sid" 'del(.seen) + {session: (if $sid == "" then null else $sid end)}' <<<"$out"
}

# All of them, at once, as one list in $ST/board.json: by stage, and by urgency in each. "since" is kept for as long as
# a sandbox stays in its stage.
stage_all() {
  local me sessions d name state _
  mkdir -p "$ST"
  me=$(cat "$ST/me" 2>/dev/null) || me=""
  if [ -z "$me" ] && command -v gh >/dev/null 2>&1; then
    me=$(gh api user --jq .login 2>/dev/null) && printf '%s' "$me" >"$ST/me"
  fi
  sessions=$(api session.list)
  d=$(mktemp -d "${TMPDIR:-/tmp}/rex-sandbox.XXXXXX") || return 1
  while IFS=$'\t' read -r name state _; do
    [ -n "$name" ] || continue
    stage_look "$name" "$state" "$me" \
      "$(jq -r --arg l "$name" "$JQ_PLAIN"' [.sessions[]? | select((.label | plain) == $l) | .session_id][0] // empty' <<<"${sessions:-{\}}")" >"$d/$name" &
  done <<EOF
$("$SELF" list --json 2>/dev/null | jq -r '.[] | [.name, .state] | @tsv')
EOF
  wait
  cat "$d"/* 2>/dev/null | jq -cs --argjson old "$(cat "$ST/board.json" 2>/dev/null || echo '[]')" --argjson now "$(date +%s)" "$(rules)"'
    map(. as $x | . + {since: ([$old[] | select(.name == $x.name and .stage == $x.stage) | .since] | first // $now)})
    | sort_by((.stage as $s | stages | index($s)), .rank, .name)' | put_file "$ST/board.json"
  rm -rf "$d"
}

# What the helper runs. $ST/shown.json is what this changed, and so what "off" puts back:
#   {order: [session], heads: {<stage>|board: session}, tabs: {"<session> <window>": {was, set}}, told: {"<name> <tty>": text}}
stage_round() {
  # One at a time: the helper's, the board's "r" and "on" would each make headings of their own. Bash makes the file
  # itself, and only when there is none, which not every mkdir does. One of over two minutes ago was left by a round
  # that was killed.
  [ -z "$(find "$ST/lock" -mmin +2 2>/dev/null)" ] || rm -f "$ST/lock"
  (set -C; : >"$ST/lock") 2>/dev/null || return 0
  stage_change
  local rc=$?
  # When the helper looks next, for the board.
  echo "$(($(date +%s) + 20))" >"$ST/next"
  rm -f "$ST/lock"
  return "$rc"
}
stage_change() {
  local shown now line sid win say key was set cur stage id want have used="" name tty state
  stage_all || return 1
  shown=$(cat "$ST/shown.json" 2>/dev/null)
  now=$(api session.list) || return 1
  [ -n "$shown" ] || shown=$(jq -c '{order: [.sessions[].session_id], heads: {}, tabs: {}, told: {}}' <<<"$now")

  # The tabs. One whose name is neither what it was nor what this gave it was named by you, and is left alone.
  for sid in $(jq -r '.[] | .session // empty' "$ST/board.json"); do
    cur=$(api_s session.view "$sid" | jq -c '[.windows[]? | {key: .window_id, value: .label}] | from_entries')
    [ -n "$cur" ] || continue
    while IFS=$'\037' read -r win say; do
      [ -n "$win" ] || continue
      have=$(jq -r --arg w "$win" '.[$w] // empty' <<<"$cur")
      [ -n "$have" ] || continue
      key="$sid $win"
      set=$(jq -r --arg k "$key" '.tabs[$k].set // empty' <<<"$shown")
      if [ -n "$set" ]; then
        [ "$have" = "$set" ] || continue
      else
        # Rex's own name for a tab that nobody named.
        [[ $have =~ ^Window\ [0-9a-f]{8}$ ]] || continue
        shown=$(jq -c --arg k "$key" --arg w "$have" '.tabs[$k] = {was: $w}' <<<"$shown")
      fi
      [ "$have" = "$say" ] || api session.set_window_label "$(jq -cn --arg s "$sid" --arg w "$win" --arg l "$say" '{session_id: $s, window_id: $w, label: $l}')" >/dev/null
      shown=$(jq -c --arg k "$key" --arg l "$say" '.tabs[$k].set = $l' <<<"$shown")
    done <<EOF
$(jq -r --arg s "$sid" "$(rules)"'.[] | select(.session == $s) | .tabs[] | select(.window) | [.window, (.say | cut(48))] | join("\u001f")' "$ST/board.json")
EOF
    # An agent that is gone: its tab has its own name again.
    while IFS=$'\037' read -r key win was set; do
      [ -n "$key" ] || continue
      [ "$(jq -r --arg w "$win" '.[$w] // empty' <<<"$cur")" != "$set" ] ||
        api session.set_window_label "$(jq -cn --arg s "$sid" --arg w "$win" --arg l "$was" '{session_id: $s, window_id: $w, label: $l}')" >/dev/null
      shown=$(jq -c --arg k "$key" 'del(.tabs[$k])' <<<"$shown")
    done <<EOF
$(jq -r --arg s "$sid" --slurpfile b "$ST/board.json" '[$b[0][] | select(.session == $s) | .tabs[].window] as $w | .tabs | to_entries[]
      | select(.key | startswith($s + " ")) | (.key | split(" ")[1]) as $x | select($w | index($x) | not) | [.key, $x, .value.was, (.value.set // "")] | join("\u001f")' <<<"$shown")
EOF
  done

  # The headings: sessions of ours with nothing in them. And the board: one with a tab on this computer.
  for stage in board $(jq -r '[.[] | select(.session) | .stage] | unique[]' "$ST/board.json"); do
    used="$used $stage"
    id=$(jq -r --arg k "$stage" '.heads[$k] // empty' <<<"$shown")
    if [ -z "$id" ] || ! jq -e --arg s "$id" 'any(.sessions[]; .session_id == $s)' <<<"$now" >/dev/null; then
      id=$(api session.create "$(jq -cn --arg l "$([ "$stage" = board ] && echo Board || stage_head "$stage")" '{label: $l}')" | jq -r '.session_id // empty')
      [ -n "$id" ] || continue
      shown=$(jq -c --arg k "$stage" --arg s "$id" '.heads[$k] = $s' <<<"$shown")
    fi
    # Its tab was closed, or it is new.
    [ "$stage" != board ] || [ "$(api_s session.list_blocks "$id" | jq '.blocks // [] | length')" != 0 ] ||
      api session.new_window "$(jq -cn --arg s "$id" --arg f "$SHELL_FLAVOR" --arg c "$SELF" \
        '{session_id: $s, focus: false, window_label: "All sandboxes", layout: {block: {flavor: $f, label: "Board", options: {shell: "none", command: [$c, "stages", "--board"]}}}}')" >/dev/null
  done
  for stage in $(jq -r '.heads | keys[]' <<<"$shown"); do
    case " $used " in *" $stage "*) continue ;; esac
    stage_drop "$(jq -r --arg k "$stage" '.heads[$k]' <<<"$shown")"
    shown=$(jq -c --arg k "$stage" 'del(.heads[$k])' <<<"$shown")
  done
  printf '%s' "$shown" | put_file "$ST/shown.json"

  # The order: yours as they are, the board, then each heading and what is under it. Moved only when it is not so.
  now=$(api session.list) || return 1
  want=$(jq -r --argjson shown "$shown" --slurpfile b "$ST/board.json" "$(rules)"'[.sessions[].session_id] as $all | [$b[0][].session | values] as $boxes | [$shown.heads[]] as $ours
    | [$all[] | select(. as $s | ($boxes + $ours) | index($s) | not)] + [$shown.heads.board // empty]
      + [stages[] as $st | ($shown.heads[$st] // empty), ($b[0][] | select(.stage == $st) | .session | values)] | .[]' <<<"$now")
  if [ "$want" != "$(jq -r '.sessions[].session_id' <<<"$now")" ]; then
    for id in $want; do api_s session.move "$id" >/dev/null; done
  fi

  # jcode's state, told to Rex in Rex's own way. Only when it changed: a word written to a terminal counts as life there,
  # and would keep the sandbox awake.
  while IFS=$'\037' read -r name tty state say; do
    [[ $tty =~ ^pts/[0-9]+$ ]] || continue
    [ "$(jq -r --arg k "$name $tty" '.told[$k] // empty' <<<"$shown")" != "$state $say" ] || continue
    stage_tell "$name" "$tty" "$state:app=jcode:msg=$(printf '%s' "$say" | base64 | tr -d '\n')" || continue
    shown=$(jq -c --arg k "$name $tty" --arg v "$state $say" '.told[$k] = $v' <<<"$shown")
  done <<EOF
$(jq -r '.[] | .name as $n | .tabs[] | select(.tty and .state) | [$n, .tty, .state, .say] | join("\u001f")' "$ST/board.json")
EOF
  printf '%s' "$shown" | put_file "$ST/shown.json"
}
stage_tell() { # name tty state
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$1.rex-sandbox" "timeout 2 printf '\\033]7501;state=$3\\033\\\\' >/dev/$2" </dev/null 2>/dev/null
}
# Closes a heading. Never one in which you opened a tab.
stage_drop() { # session
  local n
  n=$(api_s session.list_blocks "$1" | jq '.blocks // [] | length') && [ "$n" = 0 ] && api_s session.destroy "$1" >/dev/null
}

stage_off() {
  local shown key was set id cur
  rm -f "$ST/on"
  shown=$(cat "$ST/shown.json" 2>/dev/null) || { echo "stages are off"; return 0; }
  while IFS=$'\037' read -r key was set; do
    [ -n "$key" ] || continue
    cur=$(api_s session.view "${key% *}" | jq -r --arg w "${key#* }" '.windows[]? | select(.window_id == $w) | .label')
    [ "$cur" != "$set" ] || api session.set_window_label "$(jq -cn --arg s "${key% *}" --arg w "${key#* }" --arg l "$was" '{session_id: $s, window_id: $w, label: $l}')" >/dev/null
  done <<EOF
$(jq -r '.tabs | to_entries[] | [.key, .value.was, (.value.set // "")] | join("\u001f")' <<<"$shown")
EOF
  id=$(jq -r '.heads.board // empty' <<<"$shown")
  [ -z "$id" ] || api_s session.destroy "$id" >/dev/null
  for id in $(jq -r '.heads | del(.board)[]' <<<"$shown"); do stage_drop "$id"; done
  # As they were, and what came since after them.
  for id in $(api session.list | jq -r --argjson o "$(jq -c .order <<<"$shown")" '[.sessions[].session_id] as $a | ($o | map(select(. as $s | $a | index($s)))) + ($a - $o) | .[]'); do
    api_s session.move "$id" >/dev/null
  done
  for key in $(jq -r '.told | keys[] | sub(" "; "\u001f")' <<<"$shown"); do
    # (A sandbox that sleeps refuses, and is not woken for it.)
    stage_tell "${key%$'\037'*}" "${key#*$'\037'}" clear
  done
  rm -f "$ST/shown.json" "$ST/next"
  echo "stages are off. The order and the names of the tabs are back"
}

# The board's last line: how old it is, by when it was last written, and when the next look is. A countdown alone would
# run on when nothing looks any more.
stage_age() { # now, when board.json was written, when the next look is, whether one is under way
  local age=$(($1 - $2)) left=$(($3 - $1)) next
  [ "$age" -ge 0 ] || age=0
  if [ "$age" -ge 180 ]; then
    echo "⚠️  Not updated for $((age / 60)) min, this may be out of date · press r to check now"
    return
  fi
  if [ -n "${4:-}" ]; then next="checking now"; elif [ "$left" -gt 0 ]; then next="next check in about ${left}s"; else next="next check is due"; fi
  echo "Updated ${age}s ago · $next · press r to check now"
}
# The table: a line per tab, and its pull requests under it when its own words do not name them. A number opens that
# pull request in the browser.
stage_board() {
  local text="" shown="" key urls="" url t0 now at last="" width size tick=0 busy
  trap 'printf "\033[?25h"' EXIT
  while :; do
    now=$(date +%s)
    at=$(perl -e 'print +(stat shift)[9] || 0' "$ST/board.json" 2>/dev/null)
    size=$(stty size 2>/dev/null || echo "30 100")
    width=${size#* }
    [ "$width" -gt 0 ] 2>/dev/null || width=100
    # Read again when it was written, and now and then for the minutes.
    if [ "$at $size" != "$last" ] || [ $((tick % 15)) = 0 ]; then
      last="$at $size"
      text=$(jq -r --argjson now "$now" --argjson width "$width" "$(rules)"'
        def head: {needs: "\u001b[1;33m  🟠 NEEDS YOU", working: "\u001b[1;36m  🔵 WORKING", waiting: "\u001b[1;34m  ⚪ WAITING", done: "\u001b[1;32m  🟢 DONE", unknown: "\u001b[2m  ⚫ NOT KNOWN"}[.];
        ([$width - 34, 20] | max) as $room
        | . as $all | [stages[] as $s | [$all[] | select(.stage == $s)] | select(. != []) | ("", ($s | head) + "\u001b[0m",
          (.[] | . as $x | .tabs | to_entries[] | (if .key == 0 then "⛵ " + $x.name else "" end) as $n
            | ("    " + $n + (" " * ([27 - ($n | length), 1] | max)) + (.value.say + (if .key == 0 and $x.stage == "working" then ", \((($now - $x.since) / 60) | floor) min" else "" end) | cut($room))),
              (.value.under // "" | select(. != "") | "\u001b[2m" + (" " * 34) + cut($room) + "\u001b[0m")))] | .[]' "$ST/board.json" 2>/dev/null)
      urls=$(jq -r '[.[] | .links as $l | .tabs[] | .say, (.under // "") | [match("#([0-9]+)"; "g") | .captures[0].string] | .[] | $l[.] // empty]
        | reduce .[] as $u ([]; if index($u) then . else . + [$u] end) | .[:9][]' "$ST/board.json" 2>/dev/null)
      [ -z "$urls" ] || text="$text

$(printf '%s\n' "$urls" | awk '{ n = split($0, p, "/"); printf "    \033[2m%d\033[0m  open #%s  \033[2m%s\033[0m\n", NR, p[n], $0 }')"
      if [ "$text $size" != "$shown" ]; then
        printf '\033]0;Board\007\033[?25l\033[H\033[2J\033[3J%s\n' "$text"
        shown="$text $size"
      fi
    fi
    tick=$((tick + 1))
    # This line alone every second, so that the table does not flicker.
    busy=""
    [ ! -e "$ST/lock" ] || busy=1
    printf '\033[%d;1H\033[2K  \033[2m%s\033[0m' "$(($(printf '%s\n' "$text" | wc -l) + 2))" \
      "$(stage_age "$now" "${at:-0}" "$(cat "$ST/next" 2>/dev/null || echo 0)" "$busy")"
    key=""
    # No key in a second, or no terminal any more? A Mac's bash 3.2 answers 1 to both, so the clock tells them apart.
    t0=$SECONDS
    IFS= read -rsn1 -t 1 key || { [ $((SECONDS - t0)) -ge 1 ] || return 0; }
    case "$key" in
      r | R) "$SELF" stages --round </dev/null >/dev/null 2>&1 & ;;
      [1-9])
        url=$(printf '%s\n' "$urls" | sed -n "${key}p")
        case "$url" in https://github.com/*) open "$url" >/dev/null 2>&1 || "$REX" open "$url" >/dev/null 2>&1 ;; esac
        ;;
    esac
  done
}

cmd_stages() {
  need jq
  case "${1:-}" in
    --board) stage_board ;;
    --round) [ ! -e "$ST/on" ] || stage_round ;;
    on)
      use_rex && [ "$(host_tabs_probe)" = yes ] || die "stages need Rex 1.1 or later, whose app lists a sandbox's session with your others"
      command -v gh >/dev/null 2>&1 || say "the gh command is missing, so pull requests are not shown"
      mkdir -p "$ST" && : >"$ST/on"
      "$SELF" tabs --start
      stage_round
      echo "stages are on. Turn them off with: rex-sandbox stages off"
      ;;
    off) stage_off ;;
    "" | --json)
      stage_all
      if [ -n "${1:-}" ]; then cat "$ST/board.json"; else
        jq -r '.[] | .name as $n | .stage as $s | .tabs | to_entries[] | "\(if .key == 0 then $s else "" end)\t\(if .key == 0 then $n else "" end)\t\(.value.say)"' "$ST/board.json" |
          awk -F'\t' '{ printf "%-9s %-24s %s\n", $1, $2, $3 }'
      fi
      ;;
    *) die "usage: rex-sandbox stages [on|off|--json]" ;;
  esac
}
