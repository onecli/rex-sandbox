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
STAGE_FIELDS=number,url,state,isDraft,author,mergeable,reviewDecision,reviewRequests,reviews,statusCheckRollup,commits
stage_pulls() { # name me repos.json
  local name=$1 me=$2 known all n
  known=$(cat "$ST/$name.prs" 2>/dev/null)
  [ -n "$known" ] || known='[]'
  all=$(stage_pulls_of_branches "$@")
  # The one that the sandbox is named after, when it is not one of those: somebody else's that is looked at here.
  n=$(jq -r --arg n "$name" "$(rules) [named(\$n)][0] // empty | [.repo, .branch, .dir, (.number | tostring)] | join(\"\u001f\")" <<<"$3" 2>/dev/null)
  if [ -n "$n" ]; then
    local repo branch dir number got
    IFS=$'\037' read -r repo branch dir number <<<"$n"
    if ! jq -e --argjson n "$number" --arg r "$repo" 'any(.[]; .number == $n and .of[0] == $r)' <<<"${all:-[]}" >/dev/null; then
      if got=$(gh pr view "$number" -R "$repo" --json "$STAGE_FIELDS" 2>/dev/null) && [ -n "$got" ]; then
        got=$(jq -c --arg me "$me" --arg r "$repo" --arg b "#$number" --arg d "$dir" "$(rules) [.] | pulls(\$me; \$r; \$b; \$d)" <<<"$got")
      else
        # (By its number: it can have been found by a branch before.)
        got=$(jq -c --arg r "$repo" --argjson n "$number" '[.[] | select(.number == $n and .of[0] == $r)]' <<<"$known")
      fi
      all=$(printf '%s\n%s\n' "${all:-[]}" "${got:-[]}" | jq -cs 'add | unique_by(.url) | sort_by(-.number)')
    fi
  fi
  jq -c --argjson known "$known" "$(rules) kept(\$known)" <<<"${all:-[]}"
}
stage_pulls_of_branches() { # name me repos.json
  local name=$1 me=$2 repo branch dir got known
  known=$(cat "$ST/$name.prs" 2>/dev/null)
  while IFS=$'\037' read -r repo branch dir; do
    case "$branch" in "" | main | master) continue ;; esac
    if got=$(gh pr list -R "$repo" --head "$branch" --state all --limit 1 \
      --json "$STAGE_FIELDS" 2>/dev/null) && [ -n "$got" ]; then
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
    prs=$(jq -c --argjson sent "$(cat "$ST/sent.json" 2>/dev/null || echo '{}')" "$(rules) sent(\$sent)" <<<"${prs:-[]}")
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
  stage_sent_over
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

  # The headings: sessions of ours with nothing in them. And one named Sandboxes, with the board in a tab on this computer
  # and, when you have one, the manager beside it (manager.sh).
  for stage in board $(jq -r '[.[] | select(.session) | .stage] | unique[]' "$ST/board.json"); do
    used="$used $stage"
    id=$(jq -r --arg k "$stage" '.heads[$k] // empty' <<<"$shown")
    if [ -z "$id" ] || ! jq -e --arg s "$id" 'any(.sessions[]; .session_id == $s)' <<<"$now" >/dev/null; then
      id=""
      # The manager stays in Sandboxes when the stages are turned off. The board goes back to it there.
      [ "$stage" != board ] || [ ! -s "$STATE/manager/tab" ] ||
        id=$(jq -r --arg s "$(cut -d' ' -f1 "$STATE/manager/tab")" '[.sessions[] | select(.session_id == $s and .label == "Sandboxes") | .session_id][0] // empty' <<<"$now")
      [ -n "$id" ] || id=$(api session.create "$(jq -cn --arg l "$([ "$stage" = board ] && echo Sandboxes || stage_head "$stage")" '{label: $l}')" | jq -r '.session_id // empty')
      [ -n "$id" ] || continue
      shown=$(jq -c --arg k "$stage" --arg s "$id" '.heads[$k] = $s' <<<"$shown")
    fi
    # The board's tab was closed, or it is new. The manager's own is no board.
    [ "$stage" != board ] || [ -n "$(stage_board_tab "$id")" ] || {
      win=$(api_s session.view "$id" | jq -r '.windows[0].window_id // empty')
      cur=$(api session.new_window "$(jq -cn --arg s "$id" --arg f "$SHELL_FLAVOR" --arg c "$SELF" \
        '{session_id: $s, focus: false, window_label: "Board", layout: {block: {flavor: $f, label: "Board", options: {shell: "none", command: [$c, "stages", "--board"]}}}}')" | jq -r '.window_id // empty')
      # It is the first tab.
      [ -z "$win" ] || [ -z "$cur" ] || api session.move_window "$(jq -cn --arg s "$id" --arg w "$cur" --arg b "$win" '{session_id: $s, window_id: $w, before_window_id: $b}')" >/dev/null
    }
    [ "$stage" != board ] || stage_board_back "$id"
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

  # The manager, when you have one, is told what is news (manager.sh).
  if [ -e "$STATE/manager/on" ]; then
    # shellcheck source=manager.sh
    . "$ROOT/bin/manager.sh"
    manager_round
  fi
}
stage_tell() { # name tty state
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$1.rex-sandbox" "timeout 2 printf '\\033]7501;state=$3\\033\\\\' >/dev/$2" </dev/null 2>/dev/null
}
# After a restart of the computer Rex puts a tab back with a new shell in it, and what ran there is gone.
# The process in front in a terminal of this computer, by its number.
pane_pid() { # session block
  api block.method "$(jq -cn --arg s "$1" --arg b "$2" '{session_id: $s, block_id: $b, method: "process"}')" | jq -r '.foreground.pid // empty' 2>/dev/null
}
# Is that a shell that waits at its prompt? One that runs a script or a command has more in its line. No answer is no.
pane_bare() { # pid
  local line
  [ -n "$1" ] || return 1
  line=$(ps -o args= -p "$1" 2>/dev/null) || return 1
  [[ $line =~ ^-?(/[^\ ]*/)?(sh|bash|zsh|fish|dash|ksh)(\ (-l|-i|-il|-li|--login|--interactive))*\ *$ ]]
}
quoted() { jq -rn --arg t "$1" '$t | @sh'; }
# Starts a command of ours in such a shell, in its place: the tab stays where it is, and closes when the command ends.
# In one write, after what may stand at the prompt is cleared.
pane_start() { # session block args...
  local s=$1 b=$2 line
  shift 2
  line="exec env $(quoted "REX_SANDBOX_HOME=$STATE") $(quoted "REX_SANDBOX_MANAGER_AGENT=${REX_SANDBOX_MANAGER_AGENT:-jcode}") $(quoted "$SELF") $*"
  api block.method "$(jq -cn --arg s "$s" --arg b "$b" --arg l "$line" \
    '{session_id: $s, block_id: $b, method: "input", args: {parts: [{key: "ctrl+u"}, {paste: $l}, {key: "enter"}]}}')" >/dev/null
}
# The board's terminal in a session: the block we labelled so.
stage_board_tab() { # session
  api_s session.list_blocks "$1" | jq -r '[.blocks[]? | select(.label == "Board") | .block_id][0] // empty'
}
# The board's tab is there with a shell in it: the computer was restarted, and the board starts again in it.
stage_board_back() { # session
  local b
  b=$(stage_board_tab "$1")
  [ -z "$b" ] || ! pane_bare "$(pane_pid "$1" "$b")" || pane_start "$1" "$b" stages --board
}
# Closes a heading. Never one in which you opened a tab.
stage_drop() { # session
  local n
  n=$(api_s session.list_blocks "$1" | jq '.blocks // [] | length') && [ "$n" = 0 ] && api_s session.destroy "$1" >/dev/null
}

stage_off() {
  local shown key was set id cur i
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
  # The board's tab alone: the manager can be in the same session, in the middle of something.
  if [ -n "$id" ]; then
    key=$(stage_board_tab "$id")
    [ -z "$key" ] || api block.close "$(jq -cn --arg s "$id" --arg b "$key" '{session_id: $s, block_id: $b}')" >/dev/null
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
    echo "⚠️  Not updated for $((age / 60)) min, this may be out of date"
    return
  fi
  left=$(($(file_time "$ST/began") + STAGE_EVERY - $1))
  if [ -e "$ST/lock" ]; then next="checking now"
  elif [ "$left" -gt 0 ]; then next="next in ${left}s"
  else next="next is due"; fi
  echo "Updated ${age}s ago · $next"
}

# Shows a sandbox's tab in the Rex app that the board is looked at in: the one that has its terminal now, the Mac's or
# another's. Rex takes such a wish from a program only when Remote Control is on in that app, so a no is explained.
stage_go() { # session window
  local client args said
  client=$(api_s session.list_blocks "$(jq -r '.heads.board // empty' "$ST/shown.json" 2>/dev/null)" |
    jq -r --arg b "${REX_BLOCK:-}" '[.blocks[]? | select($b == "" or .block_id == $b) | .owner // empty][0] // empty')
  # Nobody has it yet: the only app there is.
  [ -n "$client" ] || client=$("$REX" --autostart=false client ls --json 2>/dev/null |
    jq -r '[.clients[]? | select(.info.kind == "app") | .client_id] | if length == 1 then .[0] else empty end' 2>/dev/null)
  args="session_id=$1"
  [ -z "$2" ] || args="$args window_id=$2"
  rm -f "$ST/said"
  [ -n "$client" ] || { echo "No Rex app was found to open the tab in" >"$ST/said"; return; }
  # shellcheck disable=SC2086 # the arguments, a word each
  said=$("$REX" --autostart=false --timeout 4s -C "$client" "do" session.select $args 2>&1) && return
  # An app that is slow to answer has often done it all the same, so only a no is a no.
  case "$said" in
    *"not accepting actions"*) echo "Turn on Remote Control to open tabs (Rex Settings, General, Client Info)" >"$ST/said" ;;
    *"did not answer"*) ;;
    *) echo "Rex did not open the tab: $(printf '%s' "$said" | head -1 | cut -c1-80)" >"$ST/said" ;;
  esac
}
stage_open() { # url
  case "$1" in https://github.com/*) "$REX" open "$1" >/dev/null 2>&1 || open "$1" >/dev/null 2>&1 ;; esac
}
# The board's button, in the background: the table follows when the sandboxes were looked at again.
stage_sent() { # sent|unsent url
  echo "✓ Noted, the board follows in a few seconds" >"$ST/said"
  if [ "$1" = sent ]; then set -- "$2"; else set -- "$2" --undo; fi
  ("$SELF" sent "$@" </dev/null >/dev/null 2>"$ST/said.err" || sed 's/^rex-sandbox: //' "$ST/said.err" | head -1 >"$ST/said") &
}
# What the terminal says after an escape: "<0, or 8 with cmd> <column> <row>" when it is a click, else nothing.
stage_mouse() {
  local c rest=""
  IFS= read -rsn1 -t 1 c && [ "$c" = "[" ] || return 0
  while IFS= read -rsn1 -t 1 c; do
    rest=$rest$c
    case "$c" in [A-Za-z~]) break ;; esac
    [ "${#rest}" -lt 24 ] || break
  done
  # The first button, let go: \033[<0;column;rowm, or 8 with a key held, as cmd.
  [[ $rest =~ ^\<([08])\;([0-9]+)\;([0-9]+)m$ ]] && echo "${BASH_REMATCH[1]} ${BASH_REMATCH[2]} ${BASH_REMATCH[3]}"
}

# The table, drawn again when it changes. Its last line alone is drawn every second, so that nothing flickers.
stage_board() {
  local now size rows cols drawn="" is got='{}' text="" shown="" lines=0 fresh key urls="" t0 quick=0 edge said to held told='{}'
  # The terminal says where it is clicked (1000), in numbers of any size (1006).
  trap 'printf "\033[?1000l\033[?1006l\033[?25h"' EXIT
  rm -f "$ST/said"
  while :; do
    now=$(date +%s)
    # (Not tput: asked from here it answers 80, whatever the size.)
    size=$(stty size 2>/dev/null)
    rows=${size% *} cols=${size#* }
    [ "${cols:-0}" -gt 0 ] 2>/dev/null || { rows=40 cols=100; }
    edge="  "
    [ "$cols" -ge 90 ] || edge=" "
    # By the minute too, for "at work, 12 min".
    is="$(file_time "$ST/board.json") $size $((now / 60)) $(file_time "$STATE/manager/log.jsonl")"
    if [ "$is" != "$drawn" ]; then
      # What the manager last told each sandbox's agent, when you have one.
      told=$(tail -n 200 "$STATE/manager/log.jsonl" 2>/dev/null | jq -cs 'map({key: .name, value: {at, text}}) | from_entries' 2>/dev/null)
      [ -n "$told" ] || told='{}'
    fi
    if [ "$is" != "$drawn" ] && got=$(jq -c --argjson now "$now" --argjson c "$cols" --argjson r "$((rows - 3))" --argjson told "$told" "$(rules) board(\$now; \$c; \$r; \$told)" "$ST/board.json" 2>/dev/null) && [ -n "$got" ]; then
      drawn=$is
      text=$(jq -r .text <<<"$got")
      urls=$(jq -r '.urls[]' <<<"$got")
      if [ "$text $size" != "$shown" ]; then
        printf '\033]0;Board\007\033[?1000h\033[?1006h\033[?25l\033[H\033[2J\033[3J%s' "$text"
        shown="$text $size"
        lines=$(printf '%s\n' "$text" | wc -l)
        # Under two lines of air: how old it is (below, every second), and what the keys do.
        lines=$((lines + 3))
        [ "$lines" -le "$((rows - 3))" ] || lines=$((rows - 3))
        printf '\033[?7l\033[%d;1H%s\033[2mpress: r   to check now\033[0m\033[%d;1H%s\033[2mcmd + click a name or a PR to open it\033[0m\033[?7h' \
          "$((lines + 1))" "$edge" "$((lines + 3))" "$edge"
      fi
    fi
    fresh=$(stage_fresh "$now")
    # What a click had to say, for ten seconds.
    said=$(cat "$ST/said" 2>/dev/null)
    if [ -n "$said" ]; then
      if [ $((now - $(file_time "$ST/said"))) -lt 10 ]; then
        case "$said" in ✓*) fresh=$said ;; *) fresh="⚠️  $said" ;; esac
      else rm -f "$ST/said"; fi
    fi
    case "$fresh" in ⚠*) key=33 ;; *) key=2 ;; esac
    # (No automatic wrap while it is written: a narrow window cuts it.)
    printf '\033[?7l\033[%d;1H\033[2K%s\033[%sm%s\033[0m\033[?7h' "$lines" "$edge" "$key" "$fresh"
    key=""
    # No key in a second, or no terminal any more? A Mac's bash 3.2 answers 1 to both, but the second one at once.
    t0=$SECONDS
    if IFS= read -rsn1 -t 1 key; then quick=0
    elif [ "$SECONDS" != "$t0" ]; then quick=0
    else quick=$((quick + 1)); [ "$quick" -lt 5 ] || return 0; fi
    case "$key" in
      r | R) ("$SELF" stages --round </dev/null >/dev/null 2>&1 &) ;;
      s | S)
        echo "✓ Which one did you send to review? Press its number" >"$ST/said"
        printf '\033[?7l\033[%d;1H\033[2K%s%s\033[?7h' "$lines" "$edge" "$(cat "$ST/said")"
        IFS= read -rsn1 -t 5 key
        rm -f "$ST/said"
        case "$key" in [1-9]) to=$(printf '%s\n' "$urls" | sed -n "${key}p"); [ -z "$to" ] || stage_sent sent "$to" ;; esac
        ;;
      [1-9]) stage_open "$(printf '%s\n' "$urls" | sed -n "${key}p")" ;;
      $'\033')
        read -r held cols rows <<<"$(stage_mouse)"
        [ -n "$rows" ] || continue
        to=$(jq -r --argjson x "$cols" --argjson y "$rows" '[.hits[]? | select(.row == $y and .from <= $x and .to >= $x)][0] // empty
          | if .act then "\(.act) \(.url)" elif .url then .url else "\(.session) \(.window // "")" end' <<<"$got")
        case "$to" in
          "") ;;
          "sent "* | "unsent "*) stage_sent "${to%% *}" "${to#* }" ;;
          # (With cmd held the app opens a link itself. Twice would be two tabs.)
          https://*) [ "$held" = 8 ] || stage_open "$to" ;;
          *) (stage_go "${to%% *}" "${to#* }" </dev/null >/dev/null 2>&1 &) ;;
        esac
        ;;
    esac
  done
}

# The pull requests of each sandbox that is on the board, a list for each.
stage_known() {
  local n
  for n in $(jq -r '.[].name' "$ST/board.json" 2>/dev/null); do cat "$ST/$n.prs" 2>/dev/null; echo; done
}
# The notes of what you sent to review that are over are taken out, so that they do not come back.
stage_sent_over() { # (by the sandboxes of the board alone: one that was deleted leaves what it last knew)
  local was now
  was=$(jq -c . "$ST/sent.json" 2>/dev/null) && [ -n "$was" ] || return 0
  now=$(stage_known | jq -cs --argjson sent "$was" "$(rules) add // [] | . as \$prs | \$sent | still_sent(\$prs)") && [ -n "$now" ] || return 0
  [ "$now" = "$was" ] || printf '%s' "$now" | put_file "$ST/sent.json"
}

# "rex-sandbox sent <number or address> [--undo]": you asked for a review where GitHub does not see it, as in a chat. A
# note on this computer, nothing is sent to anyone.
cmd_sent() {
  need jq
  local undo="" what="" got n i
  for i in "$@"; do case "$i" in --undo) undo=1 ;; -*) die "usage: rex-sandbox sent <pull request> [--undo]" ;; *) what=$i ;; esac; done
  what=${what#\#}
  [ -n "$what" ] || die "usage: rex-sandbox sent <pull request> [--undo]"
  got=$(stage_known | jq -cs --arg w "$what" 'add // [] | unique_by(.url) | map(select(.state == "OPEN" and (.url == $w or (.number | tostring) == $w)))')
  n=$(jq length <<<"${got:-[]}")
  [ "$n" != 0 ] || die "no open pull request $what is on the board"
  [ "$n" = 1 ] || die "several are named #$what, give its address: $(jq -r 'map(.url) | join(" ")' <<<"$got")"
  jq -e '.[0].head' <<<"$got" >/dev/null || die "#$what was not looked at yet, try again in a minute"
  # One at a time with the rounds and with another button, for each writes the notes again as it read them. And a round
  # that is under way read the old ones, so the one below comes after it.
  for i in $(seq 1 60); do
    ! stage_lock || break
    [ "$i" -lt 60 ] || die "the board is busy, try again in a moment"
    sleep 1
  done
  { cat "$ST/sent.json" 2>/dev/null || echo '{}'; } | jq -c --argjson p "$got" --arg undo "$undo" --argjson now "$(date +%s)" \
    '$p[0] as $p | if $undo != "" then del(.[$p.url]) else .[$p.url] = {head: $p.head, at: $now} end' | put_file "$ST/sent.json" || die "it could not be noted"
  if [ -n "$undo" ]; then echo "#$(jq -r '.[0].number' <<<"$got") is not sent to review any more"
  else echo "#$(jq -r '.[0].number' <<<"$got") is sent to review, until it is answered or pushed to"; fi
  # Shown at once.
  [ ! -e "$ST/on" ] || stage_round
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
