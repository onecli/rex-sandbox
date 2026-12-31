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
# A folder for each Rex server: the sessions, their order and what was changed are of one.
ST=$STATE/stages/$(server_key)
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

# One round at a time: the helper's, and one that is asked for on the board. Bash makes the file, and only when there is
# none ("mkdir" will not do: Ubuntu 26.04's says yes to two at once). One of over two minutes ago was left by a round that
# was killed. $ST/began is from when the last round began.
STAGE_EVERY=20
STAGE_OLD=180
stage_lock() {
  mkdir -p "$ST"
  [ -z "$(find "$ST/lock" -maxdepth 0 -mmin +2 2>/dev/null)" ] || rm -f "$ST/lock"
  (set -C; : >"$ST/lock") 2>/dev/null || return 1
  trap 'rm -f "$ST/lock"' EXIT
  : >"$ST/began"
}
file_time() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0; }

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
  local shown now sid win say key was set cur stage id want have used="" name tty state
  stage_all || return 1
  # Turned off meanwhile (looking takes a few seconds): nothing is changed any more.
  [ -e "$ST/on" ] || return 0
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
      # (Noted only when Rex did it. Else the old name would be taken for one that you gave.)
      [ "$have" = "$say" ] || api session.set_window_label "$(jq -cn --arg s "$sid" --arg w "$win" --arg l "$say" '{session_id: $s, window_id: $w, label: $l}')" >/dev/null || continue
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
    [ "$stage" != board ] || [ -n "$(stage_board_block "$id")" ] ||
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

# The board's own terminal in its session, when it is there.
stage_board_block() { api_s session.list_blocks "$1" | jq -r '[.blocks[]? | select(.label == "Board") | .block_id][0] // empty'; }

stage_off() {
  local shown key was set id cur own i
  rm -f "$ST/on"
  # A round that is under way ends first, or it would make the headings again. A lock that was left is taken over after
  # two minutes, which "find" counts as three on Linux (whole minutes, more than two), so this waits longer than that.
  for i in $(seq 1 200); do
    ! stage_lock || break
    [ "$i" -lt 200 ] || die "another round does not end. Try again in a moment"
    sleep 1
  done
  shown=$(cat "$ST/shown.json" 2>/dev/null) || { echo "stages are off"; return 0; }
  while IFS=$'\037' read -r key was set; do
    [ -n "$key" ] || continue
    cur=$(api_s session.view "${key% *}" | jq -r --arg w "${key#* }" '.windows[]? | select(.window_id == $w) | .label')
    [ "$cur" != "$set" ] || api session.set_window_label "$(jq -cn --arg s "${key% *}" --arg w "${key#* }" --arg l "$was" '{session_id: $s, window_id: $w, label: $l}')" >/dev/null
  done <<EOF
$(jq -r '.tabs | to_entries[] | [.key, .value.was, (.value.set // "")] | join("\u001f")' <<<"$shown")
EOF
  id=$(jq -r '.heads.board // empty' <<<"$shown")
  if [ -n "$id" ]; then
    # Its own terminal. A tab that you opened beside it stays, and the session with it.
    own=$(stage_board_block "$id")
    [ -z "$own" ] || api block.close "$(jq -cn --arg s "$id" --arg b "$own" '{session_id: $s, block_id: $b}')" >/dev/null
    stage_drop "$id"
  fi
  for id in $(jq -r '.heads | del(.board)[]' <<<"$shown"); do stage_drop "$id"; done
  # As they were, and what came since after them.
  for id in $(api session.list | jq -r --argjson o "$(jq -c .order <<<"$shown")" '[.sessions[].session_id] as $a | ($o | map(select(. as $s | $a | index($s)))) + ($a - $o) | .[]'); do
    api_s session.move "$id" >/dev/null
  done
  for key in $(jq -r '.told | keys[] | sub(" "; "\u001f")' <<<"$shown"); do
    # (A sandbox that sleeps refuses, and is not woken for it.)
    stage_tell "${key%$'\037'*}" "${key#*$'\037'}" clear
  done
  rm -f "$ST/shown.json"
  echo "stages are off. The order and the names of the tabs are back"
}

# The board's last line: how old it is, by when it was last written, and when it is looked at next. By what is on disk, so
# that it is true also when no round comes any more.
stage_fresh() { # now
  local age left next
  [ -f "$ST/board.json" ] || { echo "Nothing was looked at yet"; return; }
  age=$(($1 - $(file_time "$ST/board.json")))
  [ "$age" -ge 0 ] || age=0
  if [ "$age" -ge "$STAGE_OLD" ]; then
    echo "⚠️  Not updated for $((age / 60)) min, this may be out of date · press r to check now"
    return
  fi
  left=$(($(file_time "$ST/began") + STAGE_EVERY - $1))
  if [ -e "$ST/lock" ]; then next="checking now"
  elif [ "$left" -gt 0 ]; then next="next check in about ${left}s"
  else next="next check is due"; fi
  echo "Updated ${age}s ago · $next · press r to check now"
}

# The table, drawn again when it changes. Its last line alone is drawn every second, so that nothing flickers.
stage_board() {
  local now size rows cols drawn="" is got text="" shown="" lines=0 fresh key urls="" url t0 quick=0
  trap 'printf "\033[?25h"' EXIT
  while :; do
    now=$(date +%s)
    # (Not tput: asked from here it answers 80, whatever the size.)
    size=$(stty size 2>/dev/null)
    rows=${size% *} cols=${size#* }
    [ "${cols:-0}" -gt 0 ] 2>/dev/null || { rows=40 cols=100; }
    # By the minute too, for "at work, 12 min".
    is="$(file_time "$ST/board.json") $size $((now / 60))"
    if [ "$is" != "$drawn" ] && got=$(jq -c --argjson now "$now" --argjson width "$cols" "$(rules) board(\$now; \$width)" "$ST/board.json" 2>/dev/null) && [ -n "$got" ]; then
      drawn=$is
      text=$(jq -r .text <<<"$got")
      urls=$(jq -r '.urls[]' <<<"$got")
      [ -z "$urls" ] || text=$text$'\n\n  \033[2mPress a number to open that pull request in your browser\033[0m'
      if [ "$text $size" != "$shown" ]; then
        printf '\033]0;Board\007\033[?25l\033[H\033[2J\033[3J%s' "$text"
        shown="$text $size"
        lines=$(printf '%s\n' "$text" | wc -l)
        lines=$((lines + 2))
        [ "$lines" -le "$rows" ] || lines=$rows
      fi
    fi
    fresh=$(stage_fresh "$now")
    case "$fresh" in ⚠*) key=33 ;; *) key=2 ;; esac
    # (No automatic wrap while it is written: a narrow window cuts it.)
    printf '\033[?7l\033[%d;1H\033[2K  \033[%sm%s\033[0m\033[?7h' "$lines" "$key" "$fresh"
    key=""
    # No key in a second, or no terminal any more? A Mac's bash 3.2 answers 1 to both, but the second one at once.
    t0=$SECONDS
    if IFS= read -rsn1 -t 1 key; then quick=0
    elif [ "$SECONDS" != "$t0" ]; then quick=0
    else quick=$((quick + 1)); [ "$quick" -lt 5 ] || return 0; fi
    case "$key" in
      r | R) ("$SELF" stages --round </dev/null >/dev/null 2>&1 &) ;;
      [1-9])
        url=$(printf '%s\n' "$urls" | sed -n "${key}p")
        case "$url" in https://github.com/*) "$REX" open "$url" >/dev/null 2>&1 || open "$url" >/dev/null 2>&1 ;; esac
        ;;
    esac
  done
}

cmd_stages() {
  need jq
  case "${1:-}" in
    --board) stage_board ;;
    # (One that finds another at work leaves it to that one.)
    --round) [ ! -e "$ST/on" ] || ! stage_lock || stage_round ;;
    on)
      use_rex && [ "$(host_tabs_probe)" = yes ] || die "stages need Rex 1.1 or later, whose app lists a sandbox's session with your others"
      command -v gh >/dev/null 2>&1 || say "the gh command is missing, so pull requests are not shown"
      mkdir -p "$ST" && : >"$ST/on"
      "$SELF" tabs --start
      ! stage_lock || stage_round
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
