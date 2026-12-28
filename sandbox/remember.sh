#!/bin/bash
# What was open in the sandbox's terminals, so that it is there again after a long sleep. The sandbox is then on
# another machine: its files are there, its programs are not, and Rex gives every tab a new login shell.
#
#   remember.sh save   note what each terminal has open. The watcher runs it at every round (20 seconds)
#   remember.sh back   run by a new login shell (see hook): go to the folder its terminal was in, and open the
#                      agent's conversation again. Any other program that ran is named, not started
#   remember.sh hook   put that line into the login shell's profile, once
#
# The note, ~/.config/rex-sandbox/open, has a line per terminal, its fields divided by the character 0x1f:
#   terminal, start of the machine, folder, claude|jcode|run|"", conversation or command, claude's options
# Its values are data: none of them is ever run as code.
C=$HOME/.config/rex-sandbox
NOTE=$C/open
SEP=$'\037'
# One at a time: the terminals of a sandbox come back together, beside the watcher's round.
lock() { exec 9>"$NOTE.lock" && { flock 9 || true; } 2>/dev/null; }
boot() { cat "${BOOT_ID:-/proc/sys/kernel/random/boot_id}" 2>/dev/null; }

# One terminal's programs: the login shell, and the one in front of it. Prints
# "<folder><SEP><kind><SEP><what><SEP><options>". An agent's folder is its own: the shell under it may be elsewhere.
in_front() { # tty shell-pid
  local pid comm dir args id opts="" a next=""
  # An agent wherever it is in front ("back" opens it one step deeper), else what the shell started itself.
  read -r pid comm <<EOF
$(ps -t "$1" -o pid=,ppid=,stat=,comm= 2>/dev/null | awk -v p="$2" '
  $3 !~ /\+/ { next }
  $4 == "claude" || $4 == "jcode" { agent = $1 " " $4; exit }
  $2 == p && first == "" { first = $1 " " $4 }
  END { print agent != "" ? agent : first }')
EOF
  dir=$(readlink "/proc/$2/cwd")
  case "$comm" in claude | jcode) dir=$(readlink "/proc/$pid/cwd") ;; esac
  case "$dir" in *$'\n'* | *"$SEP"*) dir=$HOME ;; esac
  printf '%s%s' "$dir" "$SEP"
  [ -n "$pid" ] || { printf '%s%s' "$SEP" "$SEP"; return; }
  args=()
  while IFS= read -r -d '' a; do args+=("$a"); done 2>/dev/null <"/proc/$pid/cmdline"
  case "$comm" in
    claude)
      id=$(jq -r '.sessionId // empty' "$HOME/.claude/sessions/$pid.json" 2>/dev/null)
      # Only options that say how it runs. What it was asked is in the conversation already.
      for a in "${args[@]}"; do
        if [ -n "$next" ]; then opts="$opts $next $a" next=""; continue; fi
        case "$a" in
          --) break ;;
          --model | --permission-mode | --effort) next=$a ;;
          --model=* | --permission-mode=* | --effort=* | --dangerously-skip-permissions) opts="$opts $a" ;;
        esac
      done
      printf 'claude%s%s%s%s' "$SEP" "$id" "$SEP" "${opts# }"
      ;;
    jcode)
      id=$(head -1 "$HOME/.jcode/client_sessions/$pid" 2>/dev/null)
      printf 'jcode%s%s%s' "$SEP" "$id" "$SEP"
      ;;
    *) printf 'run%s%s%s' "$SEP" "$(printf '%s ' "${args[@]}" | tr '\n\037' '  ' | cut -c1-200 | sed 's/ *$//')" "$SEP" ;;
  esac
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
  [ "$at" = "$now" ] || { since=$(date +%s); echo "$now $since" >"$NOTE.since"; }
  while IFS= read -r line; do
    case "$seen" in *" ${line%%"$SEP"*} "*) continue ;; esac
    [ $(($(date +%s) - since)) -lt 600 ] || continue
    case "$line" in *"$SEP$now$SEP"*) ;; ?*) new="$new$line
" ;; esac
  done 2>/dev/null <"$NOTE"
  [ "$(printf '%s' "$new")" = "$(cat "$NOTE" 2>/dev/null)" ] && return 0
  (umask 077; printf '%s' "$new" >"$NOTE.new") && mv "$NOTE.new" "$NOTE"
}

back() {
  local line since dir kind what opts block args=()
  [ -n "${REX_BLOCK:-}" ] || return 0
  line=$(grep "^$REX_BLOCK$SEP" "$NOTE" 2>/dev/null | head -1)
  [ -n "$line" ] || return 0
  IFS=$SEP read -r block since dir kind what opts <<EOF
$line
EOF
  # On the same start of the machine this is only another login shell in that terminal.
  [ "$since" != "$(boot)" ] || return 0
  # Taken out first, so that what does not open is not tried again by every new shell.
  (lock; umask 077; grep -v "^$block$SEP" "$NOTE" >"$NOTE.new"; mv "$NOTE.new" "$NOTE")
  cd "$dir" 2>/dev/null || cd "$HOME" || return 0
  # The folder for the login shell that ran this.
  [ -z "${1:-}" ] || pwd >"$1"
  case "$kind" in
    claude)
      printf '  Opening your Claude Code conversation again\n'
      read -ra args <<<"$opts"
      if [[ $what =~ ^[A-Za-z0-9-]+$ ]] && ls "$HOME"/.claude/projects/*/"$what.jsonl" >/dev/null 2>&1; then claude "${args[@]}" --resume "$what"; else claude "${args[@]}" --continue; fi
      ;;
    jcode)
      printf '  Opening your jcode conversation again\n'
      if [[ $what =~ ^[A-Za-z0-9_-]+$ ]]; then jcode --resume "$what"; else jcode; fi
      ;;
    run) printf '  The sandbox slept. This was running here and was not started again:\n  %s\n' "$(printf '%s' "$what" | tr -d '\000-\037')" ;;
  esac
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
  grep -q 'rex-sandbox/remember.sh' "$f" 2>/dev/null && return 0
  # shellcheck disable=SC2016 # it is the profile that expands it
  printf '\n%s\n' 'case $- in *i*) [ ! -s ~/.config/rex-sandbox/open ] || { rs=$(mktemp); bash ~/.config/rex-sandbox/remember.sh back "$rs"; [ ! -s "$rs" ] || cd "$(cat "$rs")"; rm -f "$rs"; unset rs; } ;; esac' >>"$f"
}

case "${1:-}" in
  save | hook) "$1" ;;
  back) back "${2:-}" ;;
esac
