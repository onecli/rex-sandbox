#!/bin/bash
# What was open in the sandbox's terminals, so that it is there again after a long sleep. The sandbox is then on
# another machine: its files are there, its programs are not, and Rex gives every tab a new login shell.
#
#   remember.sh save   note what each terminal has open. The watcher runs it at every round (20 seconds)
#   remember.sh back   run by a new login shell (see hook): go to the folder its terminal was in, and open the
#                      agent's conversation again. Any other program that ran is named, not started
#   remember.sh hook   put that line into the login shell's profile, once, one that has jcode show images, and one
#                      that has what you copy reach your computer
#   remember.sh keep <command...>   start this command again, from the folder you are in, each time the sandbox comes
#                      back on another machine: a demo, a development server. It does not start it now
#   remember.sh drop [command...]   take it off that list, or everything of this folder
#   remember.sh kept   show the list
#
# The note, ~/.config/rex-sandbox/open, has a line per terminal, its fields divided by the character 0x1f:
#   terminal, start of the machine, folder, claude|codex|...|run|"", conversation or command, the agent's options
# A line whose terminal begins with "away:" is of a session that was put away (rex-sandbox away). Its terminal is
# closed, and the line waits for the one that stands for it when the session comes back. Once taken it begins with
# "taken:", until the next time: only some of the tabs may have opened, and closed again before the rest did.
# Its values are data: none of them is ever run as code. The list of "keep", ~/.config/rex-sandbox/keep, is the
# opposite: a folder and a command per line, there to be run.
C=$HOME/.config/rex-sandbox
NOTE=$C/open
KEEP=$C/keep
SEP=$'\037'
# One at a time: the terminals of a sandbox come back together, beside the watcher's round.
lock() { exec 9>"$NOTE.lock" && { flock 9 || true; } 2>/dev/null; }
boot() { cat "${BOOT_ID:-/proc/sys/kernel/random/boot_id}" 2>/dev/null; }

# A folder by the name it has on every machine. After a long sleep Boat swaps the home folder under programs that
# are already running, and the system then calls theirs /var/lib/ascii-lazy/retired/home/..., which the next machine
# does not have.
own_path() {
  case "$1" in
    "${LAZY:-/var/lib/ascii-lazy}"/*/home | "${LAZY:-/var/lib/ascii-lazy}"/*/home/*)
      local rest=${1#"${LAZY:-/var/lib/ascii-lazy}"/*/home}
      if [ -d "$HOME$rest" ]; then printf '%s' "$HOME$rest"; return; fi
      ;;
  esac
  printf '%s' "$1"
}

# One terminal's programs: the login shell, and the one in front of it. Prints
# "<folder><SEP><kind><SEP><what><SEP><options>". An agent's folder is its own: the shell under it may be elsewhere.
in_front() { # tty shell-pid
  local pid comm dir args id opts="" a next=""
  # An agent wherever it is in front ("back" opens it one step deeper), else what the shell started itself.
  read -r pid comm <<EOF
$(ps -t "$1" -o pid=,ppid=,stat=,comm=,args= 2>/dev/null | awk -v p="$2" '
  $3 !~ /\+/ { next }
  $4 ~ /^(claude|jcode|codex|opencode|pi)$/ { agent = $1 " " $4; exit }
  $5 ~ /\/cursor-agent$/ { agent = $1 " cursor-agent"; exit }
  $2 == p && first == "" { first = $1 " " $4 }
  END { print agent != "" ? agent : first }')
EOF
  dir=$(readlink "/proc/$2/cwd")
  case "$comm" in claude | jcode | codex | opencode | pi | cursor-agent) a=$(readlink "/proc/$pid/cwd") && dir=$a ;; esac
  case "$dir" in *$'\n'* | *"$SEP"*) dir=$HOME ;; esac
  printf '%s%s' "$(own_path "$dir")" "$SEP"
  [ -n "$pid" ] || { printf '%s%s' "$SEP" "$SEP"; return; }
  args=()
  while IFS= read -r -d '' a; do args+=("$a"); done 2>/dev/null <"/proc/$pid/cmdline"
  # The conversation, for those that say which one is open. The others continue the newest one of the folder.
  case "$comm" in
    claude) id=$(jq -r '.sessionId // empty' "$HOME/.claude/sessions/$pid.json" 2>/dev/null) ;;
    jcode) id=$(head -1 "$HOME/.jcode/client_sessions/$pid" 2>/dev/null) ;;
    codex) id=$(readlink "/proc/$pid/fd/"* 2>/dev/null | sed -nE 's/.*\/rollout-.*-([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})\.jsonl$/\1/p' | head -1) ;;
    opencode | pi | cursor-agent) id="" ;;
    *)
      printf 'run%s%s%s' "$SEP" "$(printf '%s ' "${args[@]}" | tr '\n\037' '  ' | cut -c1-200 | sed 's/ *$//')" "$SEP"
      return
      ;;
  esac
  # Only options that say how it runs. What it was asked is in the conversation already.
  for a in "${args[@]}"; do
    if [ -n "$next" ]; then opts="$opts $next $a" next=""; continue; fi
    case "$comm:$a" in
      *:--) break ;;
      claude:--model | claude:--permission-mode | claude:--effort) next=$a ;;
      claude:--model=* | claude:--permission-mode=* | claude:--effort=* | claude:--dangerously-skip-permissions) opts="$opts $a" ;;
      codex:-m | codex:--model | codex:-s | codex:--sandbox | codex:-a | codex:--ask-for-approval | codex:-p | codex:--profile) next=$a ;;
      codex:--model=* | codex:--sandbox=* | codex:--ask-for-approval=* | codex:--profile=* | codex:--full-auto | codex:--dangerously-bypass-approvals-and-sandbox) opts="$opts $a" ;;
      opencode:-m | opencode:--model | opencode:--agent | pi:--model | pi:--provider | cursor-agent:--model) next=$a ;;
      opencode:--model=* | opencode:--agent=* | pi:--model=* | pi:--provider=* | cursor-agent:--model=* | cursor-agent:--force) opts="$opts $a" ;;
    esac
  done
  printf '%s%s%s%s%s' "$comm" "$SEP" "$id" "$SEP" "${opts# }"
}

# One word is a line for the shell, several are a command and its arguments, kept apart as they were given.
line_of() {
  local cmd=$1
  [ $# -eq 1 ] || { cmd=$(printf '%q ' "$@"); cmd=${cmd% }; }
  printf '%s%s%s' "$(own_path "$PWD")" "$SEP" "$cmd"
}
keep() { # command...
  local line
  [ $# -gt 0 ] || { echo "usage: remember.sh keep <command...>" >&2; return 1; }
  line=$(line_of "$@")
  case "$line" in *$'\n'*) echo "one line, please: put it in a script" >&2; return 1 ;; esac
  lock
  umask 077
  # Not started now, so it counts as started on this machine.
  printf '%s%s%s\n' "$(boot)" "$SEP" "$line" >>"$KEEP.done"
  grep -qxF -- "$line" "$KEEP" 2>/dev/null || printf '%s\n' "$line" >>"$KEEP"
  echo "Starts again after a long sleep, in $PWD: ${line#*"$SEP"}"
}
drop() { # [command...]
  [ -f "$KEEP" ] || return 0
  lock
  umask 077
  if [ $# -gt 0 ]; then grep -vxF -- "$(line_of "$@")" "$KEEP" >"$KEEP.new"
  else D="$(own_path "$PWD")$SEP" awk 'index($0, ENVIRON["D"]) != 1' "$KEEP" >"$KEEP.new"; fi
  mv "$KEEP.new" "$KEEP"
}
log_of() { echo "$C/keep-$(printf '%s' "$1" | cksum | cut -d' ' -f1).log"; }
kept() {
  local line
  [ -f "$KEEP" ] || return 0
  while IFS= read -r line; do printf '%s\t%s\t%s\n' "${line%%"$SEP"*}" "${line#*"$SEP"}" "$(log_of "$line")"; done 2>/dev/null <"$KEEP"
}

# Start what is on the list and was not started on this machine yet, each in its folder and by itself, so that one
# that fails stops no other. One that could not be started is tried again at the next round. As a service of yours,
# because what the watcher starts ends with the watcher.
start_kept() { # start-of-the-machine
  local line log why
  [ -f "$KEEP" ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] && ! grep -qxF -- "$1$SEP$line" "$KEEP.done" 2>/dev/null || continue
    log=$(log_of "$line")
    why=$(XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)} systemd-run --user --quiet --collect --unit "$(basename "$log" .log | sed 's/^/rex-sandbox-/')" \
      -p RemainAfterExit=yes -p KillMode=process --working-directory="${line%%"$SEP"*}" \
      bash -lc 'exec >"$1" 2>&1; eval "$2"' keep "$log" "${line#*"$SEP"}" </dev/null 2>&1) ||
      { printf 'It could not be started, and is tried again: %s\n' "$why" >"$log"; continue; }
    (umask 077; printf '%s%s%s\n' "$1" "$SEP" "$line" >>"$KEEP.done")
  done 2>/dev/null <"$KEEP"
}

save() {
  local now pid tty block at since new="" seen="" line
  # While the machine stops, its programs end one by one. That is not you closing them.
  [ "$(systemctl is-system-running 2>/dev/null)" != stopping ] || return 0
  now=$(boot)
  lock
  while read -r pid tty; do
    # Rex tells each of its terminals which one it is.
    block=$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null | sed -n 's/^REX_BLOCK=//p' | head -1)
    [ -n "$block" ] || continue
    # Not noted anew before its shell has read what was there: "back" takes the old line out.
    if grep -q "^$block$SEP" "$NOTE" 2>/dev/null && ! grep -q "^$block$SEP$now$SEP" "$NOTE" && [ "$(ps -o etimes= -p "$pid" | tr -d ' ')" -lt 60 ]; then continue; fi
    new="$new$block$SEP$now$SEP$(in_front "$tty" "$pid")
"
    seen="$seen $block "
  done <<EOF
$(ps -eo pid=,tty=,stat=,comm= | awk '$2 ~ /^pts/ && $3 ~ /s/ { print $1, $2 }')
EOF
  # Terminals that are not back yet keep their line, for ten minutes after the first round on this machine. (Not
  # after its start: the machine can have been running before it was given this disk.) One you closed here loses it.
  read -r at since 2>/dev/null <"$NOTE.since"
  if [ "$at" != "$now" ]; then
    since=$(date +%s)
    echo "$now $since" >"$NOTE.since"
  fi
  start_kept "$now"
  while IFS= read -r line; do
    # Of a session that was put away: kept until the terminal that stands for it takes it (back).
    case "$line" in away:* | taken:*) new="$new$line
"; continue ;; esac
    case "$seen" in *" ${line%%"$SEP"*} "*) continue ;; esac
    [ $(($(date +%s) - since)) -lt 600 ] || continue
    case "$line" in *"$SEP$now$SEP"*) ;; ?*) new="$new$line
" ;; esac
  done 2>/dev/null <"$NOTE"
  [ "$(printf '%s' "$new")" = "$(cat "$NOTE" 2>/dev/null)" ] && return 0
  (umask 077; printf '%s' "$new" >"$NOTE.new") && mv "$NOTE.new" "$NOTE"
}

back() {
  local line="" since dir kind what opts block args=() was=""
  [ -n "${REX_BLOCK:-}" ] || return 0
  # A terminal that stands for one of a session that was put away (REX_SANDBOX_WAS, which rex-sandbox gives it as
  # the session comes back): that one's line, once. It goes before a line of its own, which the watcher can have
  # written a moment ago. Afterwards, and in every other terminal, its own line.
  if [[ ${REX_SANDBOX_WAS:-} =~ ^[A-Za-z0-9:_-]+$ ]]; then
    line=$(grep "^away:$REX_SANDBOX_WAS$SEP" "$NOTE" 2>/dev/null | head -1)
    [ -z "$line" ] || was=1
  fi
  [ -n "$line" ] || line=$(grep "^$REX_BLOCK$SEP" "$NOTE" 2>/dev/null | head -1)
  [ -n "$line" ] || return 0
  IFS=$SEP read -r block since dir kind what opts <<EOF
$line
EOF
  # On the same start of the machine this is only another login shell in that terminal. Not when it stands for
  # another: that one is closed, whether the machine slept since or not.
  [ -n "$was" ] || [ "$since" != "$(boot)" ] || return 0
  # Taken out first, so that what does not open is not tried again by every new shell.
  (lock; umask 077; { grep -v "^$block$SEP" "$NOTE"; [ -z "$was" ] || printf 'taken:%s\n' "${line#away:}"; } >"$NOTE.new"; mv "$NOTE.new" "$NOTE")
  # A line of before own_path can still have the other name.
  dir=$(own_path "$dir")
  cd "$dir" 2>/dev/null || cd "$HOME" || return 0
  # The folder for the login shell that ran this.
  [ -z "${1:-}" ] || pwd >"$1"
  read -ra args <<<"$opts"
  # Images in jcode, and copies that reach your computer (see hook). The profile of an older sandbox can have those
  # lines after the one that runs this.
  export JCODE_MERMAID_PICKER_PROBE="${JCODE_MERMAID_PICKER_PROBE:-1}"
  export JCODE_PERF_TIER="${JCODE_PERF_TIER:-reduced}"
  if [ -z "${SSH_TTY:-}" ] && t=$(tty); then export SSH_TTY=$t; fi
  case "$kind" in
    claude)
      if [[ $what =~ ^[A-Za-z0-9-]+$ ]] && ls "$HOME"/.claude/projects/*/"$what.jsonl" >/dev/null 2>&1; then again "Claude Code" claude --resume "$what"; else again "Claude Code" claude --continue; fi
      ;;
    jcode) if [[ $what =~ ^[A-Za-z0-9_-]+$ ]]; then again jcode jcode --resume "$what"; else jcode; fi ;;
    codex) if [[ $what =~ ^[0-9a-f-]+$ ]]; then again Codex codex resume "$what"; else again Codex codex resume --last; fi ;;
    opencode) again OpenCode opencode --continue ;;
    pi) again Pi pi --continue ;;
    cursor-agent) again Cursor cursor-agent --continue ;;
    run)
      what=$(printf '%s' "$what" | tr -d '\000-\037')
      if grep -qF -- "$dir$SEP" "$KEEP" 2>/dev/null; then printf '  The sandbox slept. This was running here: %s\n  What you listed for this folder was started again in the background (remember.sh kept).\n' "$what"
      else printf '  The sandbox slept. This was running here and was not started again:\n  %s\n' "$what"; fi
      ;;
  esac
}

# Open a conversation again with the options it had (args, from "back"). One that ends at once with an error, as
# when nothing had been said yet, gives way to the agent as it starts by itself.
again() { # name command...
  local t=$SECONDS name=$1
  shift
  printf '  Opening your %s conversation again\n' "$name"
  "$@" ${args[@]+"${args[@]}"} || { [ $((SECONDS - t)) -ge 3 ] || "$1" ${args[@]+"${args[@]}"}; }
}

hook() {
  local f=$HOME/.profile
  [ -f "$HOME/.bash_login" ] && f=$HOME/.bash_login
  [ -f "$HOME/.bash_profile" ] && f=$HOME/.bash_profile
  # What an older version put there started only the agent of the project.
  if grep -q 'project.sh --resume' "$f" 2>/dev/null; then
    grep -v 'project.sh --resume' "$f" >"$f.new" && cat "$f.new" >"$f"
    rm -f "$f.new"
  fi
  # Rex shows images, but jcode does not know that and draws blocks. With this it asks the terminal. Your own
  # value stays. (The first tab of a project starts jcode itself: project.sh.)
  # shellcheck disable=SC2016 # it is the profile that expands it
  grep -q 'JCODE_MERMAID_PICKER_PROBE' "$f" 2>/dev/null ||
    printf '\n%s\n' '[ "${TERM_PROGRAM:-}" != rex ] || export JCODE_MERMAID_PICKER_PROBE="${JCODE_MERMAID_PICKER_PROBE:-1}"' >>"$f"
  # The terminal is on your computer, and the sandbox has a desktop with a clipboard of its own, where a copy would
  # stay. SSH_TTY is how a program knows, and then sends what you copy to the terminal. jcode also draws less often
  # then (12 times a second), which JCODE_PERF_TIER sets back to 30.
  # shellcheck disable=SC2016 # it is the profile that expands it
  grep -q 'export SSH_TTY' "$f" 2>/dev/null ||
    printf '\n%s\n' '[ "${TERM_PROGRAM:-}" != rex ] || { export JCODE_PERF_TIER="${JCODE_PERF_TIER:-reduced}"; [ -n "${SSH_TTY:-}" ] || { SSH_TTY=$(tty) && export SSH_TTY || unset SSH_TTY; }; }' >>"$f"
  grep -q 'rex-sandbox/remember.sh' "$f" 2>/dev/null && return 0
  # shellcheck disable=SC2016 # it is the profile that expands it
  printf '\n%s\n' 'case $- in *i*) [ ! -s ~/.config/rex-sandbox/open ] || { rs=$(mktemp); bash ~/.config/rex-sandbox/remember.sh back "$rs"; [ ! -s "$rs" ] || cd "$(cat "$rs")"; rm -f "$rs"; unset rs; } ;; esac' >>"$f"
}

# The session of these terminals is put away (rex-sandbox away) or, with --end, comes back: what is open in each is
# kept in a line under "away:" and the terminal's name, for the one that will stand for it.
# Rex gives a terminal one name on your computer, which is the one rex-sandbox knows, and another in here
# (REX_BLOCK). It makes both by one clock, the one in here right after the other, and a name begins with its
# time. So the terminals of the session are those named in here after the session's first one there, and with
# both in order the first is the first, and so on. When there are not as many in here as there, nothing is
# kept: a guess could open a conversation in another's tab. (As the session comes back it is in order all the
# same, for there is nothing better then.) What was kept before stays kept.
# With --end such a terminal can be running still, though no tab shows it any more: after a sleep so short that
# its programs went on, or started again by Rex in here with the machine. It is noted as it is now, and ended, in
# Rex in here too, which would start it again. A line kept for a terminal that is none of these was never taken,
# and never will be. Answers "away <how many lines it keeps>", which is how rex-sandbox knows that this ran.
away() { # [--end] terminal...
  local end="" t r line p s n=0 new="" theirs ours all first need="" gone="" PATH=$HOME/.local/bin:$PATH
  [ "${1:-}" != --end ] || { end=1; shift; }
  save
  lock
  umask 077
  theirs=$(printf '%s\n' "$@" | grep -E '^[A-Za-z0-9:_-]+$' | LC_ALL=C sort -u)
  first=$(printf '%s\n' "$theirs" | head -1)
  [ -n "$first" ] || { echo "away 0"; return 0; }
  ours=$(cut -d "$SEP" -f1 "$NOTE" 2>/dev/null | grep -vE '^(away|taken):' | F=$first LC_ALL=C awk '$0 > ENVIRON["F"]' | LC_ALL=C sort -u)
  # Never close an extra terminal simply because it started later.
  # shellcheck disable=SC2086
  [ "$(set -- $ours; echo $#)" -le "$#" ] || { echo "extra terminals"; return 0; }
  all=$ours
  # Failed Done creation leaves the original terminals alive. Refresh their snapshots on retry.
  for t in $theirs; do
    [ -n "$end" ] && grep -q "^away:$t$SEP" "$NOTE" 2>/dev/null || need="$need$t "
  done
  # shellcheck disable=SC2086 # counted as words
  if [ -z "$end" ] && [ "$(set -- $need; echo $#)" != "$(set -- $ours; echo $#)" ]; then
    echo "not as many here as there: $(set -- $ours; echo $#) and $(set -- $need; echo $#)"
    return 0
  fi
  for t in $theirs; do
    case " $need " in
      *" $t "*)
        # The next of ours, in order.
        r=${ours%%$'\n'*}
        if [ -n "$r" ]; then
          case "$ours" in *$'\n'*) ours=${ours#*$'\n'} ;; *) ours="" ;; esac
          line=$(grep "^$r$SEP" "$NOTE" 2>/dev/null | head -1)
          gone="$gone $r "
        else
          # The one that took its line is gone too, and what was open in it is no longer noted.
          line=$(grep "^taken:$t$SEP" "$NOTE" 2>/dev/null | head -1)
          [ -n "$line" ] || continue
        fi
        line=away:$t$SEP${line#*"$SEP"}
        ;;
      *) line=$(grep "^away:$t$SEP" "$NOTE" 2>/dev/null | head -1) ;;
    esac
    new="$new$line
"
    n=$((n + 1))
  done
  if [ -n "$end" ]; then
    # (Not started when it does not run: that is the case in a test, never in a sandbox.)
    s=$(rex --autostart=false ls --json 2>/dev/null | jq -r '.sessions // [] | .[].session_id' 2>/dev/null)
    for r in $all; do
      gone="$gone $r "
      for t in $s; do rex --autostart=false api call block.close "$(jq -cn --arg s "$t" --arg b "$r" '{session_id: $s, block_id: $b}')" >/dev/null 2>&1; done
      for p in $(ps -eo pid=,tty= | awk '$2 ~ /^pts/ { print $1 }'); do
        [ "$(tr '\0' '\n' <"/proc/$p/environ" 2>/dev/null | sed -n 's/^REX_BLOCK=//p' | head -1)" != "$r" ] || kill -HUP "$p" 2>/dev/null
      done
    done
  fi
  # The lines of other terminals stay as they are. Of these, the kept ones are what is left.
  while IFS= read -r line; do
    case "$line" in away:* | taken:*) continue ;; esac
    case "$gone" in *" ${line%%"$SEP"*} "*) continue ;; esac
    [ -z "$line" ] || new="$new$line
"
  done 2>/dev/null <"$NOTE"
  printf '%s' "$new" >"$NOTE.new" && mv "$NOTE.new" "$NOTE"
  echo "away $n"
}

case "${1:-}" in
  save | hook) "$1" ;;
  back) back "${2:-}" ;;
  keep | drop | kept | away) "$@" ;;
esac
