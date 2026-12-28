#!/bin/bash
# What the first tab of a session with a project runs, inside the sandbox (rex-sandbox new --repo, --agent,
# --task). It clones the repository, makes the branch and starts the agent, and shows it: what goes wrong is
# read where it happened. It always ends in a shell, so a failed clone or an agent that was quit leaves a
# terminal and not a closed tab. The vault is connected before the tab opens, so git reaches private
# repositories the way every other call of the sandbox does.
#
# project.json beside it says what to do. Its values are data: none of them is ever run as code.
C=$HOME/.config/rex-sandbox
OPEN=$C/agent-open
shell() { exec bash -l; }
boot() { cat /proc/sys/kernel/random/boot_id 2>/dev/null; }

# Start the agent, and note while it is open: in which tab, since which start of the machine, which agent and
# where. After a long sleep a sandbox is on another machine: its files are there, its programs are not, and Rex
# gives the tab a new login shell. That shell finds the note and runs this script with --resume (see hook).
# When the agent was quit the note goes. When the machine is being stopped it was not quit, and the note stays.
open_agent() { # agent [arguments...]
  printf '%s\n' "${REX_BLOCK:-}" "$(boot)" "$1" "$PWD" >"$OPEN"
  "$@"
  (sleep 1; [ "$(systemctl is-system-running 2>/dev/null)" = stopping ] || rm -f "$OPEN") >/dev/null 2>&1 &
}

# The line in the login shell's profile that reopens the agent. Written once.
hook() {
  local f=$HOME/.profile
  [ -f "$HOME/.bash_login" ] && f=$HOME/.bash_login
  [ -f "$HOME/.bash_profile" ] && f=$HOME/.bash_profile
  grep -q 'rex-sandbox/project.sh' "$f" 2>/dev/null ||
    printf '\n%s\n' 'case $- in *i*) [ ! -f ~/.config/rex-sandbox/agent-open ] || bash ~/.config/rex-sandbox/project.sh --resume ;; esac' >>"$f"
}

if [ "${1:-}" = --resume ]; then
  { read -r block; read -r since; read -r agent; read -r dir; } <"$OPEN" 2>/dev/null
  # Only the agent's own tab, and only on another start of the machine: otherwise it is still open there.
  [ -n "${REX_BLOCK:-}" ] && [ "$REX_BLOCK" = "$block" ] && [ "$since" != "$(boot)" ] || exit 0
  # Taken by moving it, so that an agent that does not start is not tried again by every new shell.
  mv "$OPEN" "$OPEN.last" 2>/dev/null && cd "$dir" || exit 0
  echo "  The sandbox slept, and $agent was closed. Opening its conversation again"
  case "$agent" in
    claude) open_agent claude --continue ;;
    jcode)
      # The newest conversation of this folder that a person had, not one an agent started for itself.
      id=$(ls -t "$HOME"/.jcode/sessions/*.json 2>/dev/null | while IFS= read -r f; do
        found=$(jq -r --arg d "$dir" 'select(.working_dir == $d and .parent_id == null) | .id' "$f" 2>/dev/null)
        [ -z "$found" ] || { echo "$found"; break; }
      done)
      if [ -n "$id" ]; then open_agent jcode --resume "$id"; else open_agent jcode; fi
      ;;
  esac
  exit 0
fi

# It starts once. Two tabs can run this, when two wakes at a time open the tab that "new" could not. The file is
# taken by moving it, which only the first of them can do. The other one is a plain shell.
mv "$C/project.json" "$C/project.started.json" 2>/dev/null || shell
get() { jq -r --arg k "$1" '.[$k] // empty | tostring' "$C/project.started.json"; }
repo=$(get repo) branch=$(get branch) agent=$(get agent) task=$(get task) trusted=$(get trusted)

stop() {
  printf '\n  \342\234\227 %s\n' "$1"
  [ -z "$task" ] || printf '\n  The task was not started:\n  %s\n' "$task"
  echo
  shell
}

# Whether a folder is a clone of the repository that was asked for, and not of another one of the same name.
is_clone() {
  local at
  # As it was written down: "remote get-url" would answer with the rewrites of git's settings applied.
  at=$(git -C "$1" config --local --get remote.origin.url 2>/dev/null) || return 1
  at=${at%/} at=${at%.git}
  case "$at" in *github.com[:/]*) ;; *) return 1 ;; esac
  [ "$(printf '%s' "${at##*github.com[:/]}" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" ]
}

if [ -n "$repo" ]; then
  dir=$HOME/${repo#*/}
  # Something else has that name: owner-name then.
  [ -e "$dir" ] && ! is_clone "$dir" && dir=$HOME/${repo%%/*}-${repo#*/}
  if [ -e "$dir" ]; then
    is_clone "$dir" || stop "$dir is there already and is not $repo"
    # It came with a saved image. The branch starts from what the repository is now.
    echo "  Updating $repo"
    cd "$dir" || stop "could not open $dir"
    GIT_TERMINAL_PROMPT=0 git fetch origin || stop "$repo could not be updated. It is in $dir as the image had it"
    git remote set-head origin --auto >/dev/null 2>&1
    from=origin/HEAD
  else
    echo "  Cloning $repo"
    # Without the old versions of its files, which git fetches when they are asked for.
    GIT_TERMINAL_PROMPT=0 git clone --filter=blob:none "https://github.com/$repo" "$dir" ||
      stop "$repo could not be cloned. Does your vault's GitHub service reach it?"
    cd "$dir" || stop "could not open $dir"
    from=HEAD
  fi
  if [ "$from" = HEAD ] && ! git rev-parse -q --verify HEAD >/dev/null; then
    git switch -q --orphan "$branch"
  else
    git switch -q --no-track -c "$branch" "$from"
  fi || stop "the branch $branch could not be made. You are on $(git branch --show-current)"
fi

[ "$agent" = shell ] && shell

# Your own setup may be what installs the agent, and it runs beside the rest.
if [ -f "$C/custom.sh" ] && [ ! -f "$C/custom-done" ]; then
  echo "  Waiting for your own setup (custom.sh) to finish"
  for _ in $(seq 600); do
    [ -f "$C/custom-done" ] && break
    sleep 0.3
  done
  [ -f "$C/custom-done" ] || stop "your own setup (custom.sh) is still running after three minutes, so $agent was not started. Its output is in /tmp/rex-sandbox-custom.log"
fi
hash -r
command -v "$agent" >/dev/null 2>&1 || stop "$agent is not in this sandbox. Install it in ~/.config/rex-sandbox/custom.sh on your computer"

# jcode has no option to start with a first message, and on a new machine it first asks how to begin. So this
# answers that question (a new session in this folder) and types the task, once jcode waits for it. It can draw
# its prompt for a moment before the question, so the prompt counts when it has stood for two seconds.
jcode_begin() {
  local screen i asked="" stood=0
  for i in $(seq 240); do
    sleep 0.25
    screen=$(rex capture -b "$REX_BLOCK" --trim 2>/dev/null) || continue
    if printf '%s\n' "$screen" | grep -q 'How would you like to begin'; then
      stood=0
      # Answered again only when the first answer did not arrive.
      [ -n "$asked" ] && [ $((i - asked)) -lt 12 ] && continue
      asked=$i
      rex send-key -b "$REX_BLOCK" right
      sleep 0.3
      rex send-key -b "$REX_BLOCK" enter
    elif printf '%s\n' "$screen" | grep -Eq '^ *1[>›]'; then
      stood=$((stood + 1))
      [ "$stood" -ge 8 ] || continue
      [ -n "$task" ] || return
      # As a paste, so that a line break in the task does not send half of it. (Rex 1.0 has no --submit.)
      rex send -b "$REX_BLOCK" -- "$(printf '\033[200~%s\033[201~' "$(printf '%s' "$task" | tr -d '\033')")"
      sleep 0.3
      rex send-key -b "$REX_BLOCK" enter
      return
    else
      stood=0
    fi
  done
}

hook
case "$agent" in
  claude)
    # Claude Code asks once whether you trust a folder. Yes for a repository you named in REPOS.
    if [ "$trusted" = true ]; then
      f=$HOME/.claude.json
      [ -s "$f" ] || echo '{}' >"$f"
      jq --arg d "$PWD" '.projects[$d].hasTrustDialogAccepted = true' "$f" >"$f.new" && mv "$f.new" "$f"
    fi
    open_agent claude ${task:+-- "$task"}
    ;;
  jcode)
    helper=""
    if [ -n "${REX_BLOCK:-}" ]; then
      jcode_begin >/dev/null 2>&1 &
      helper=$!
    fi
    open_agent jcode
    # It may still be waiting to type the task, and must not type it into what runs here next.
    [ -z "$helper" ] || { kill "$helper" && wait "$helper"; } 2>/dev/null
    ;;
esac
shell
