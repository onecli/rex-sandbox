#!/bin/bash
# What the first tab of a session with a project runs, inside the sandbox (rex-sandbox new --repo, --agent,
# --task). It clones the repository, makes the branch and starts the agent, and shows it: what goes wrong is
# read where it happened. It always ends in a shell, so a failed clone or an agent that was quit leaves a
# terminal and not a closed tab. The vault is connected before the tab opens, so git reaches private
# repositories the way every other call of the sandbox does.
#
# project.json beside it says what to do. Its values are data: none of them is ever run as code.
C=$HOME/.config/rex-sandbox
shell() { exec bash -l; }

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

# This terminal is on your computer, and the sandbox has a desktop with a clipboard of its own, where a copy would
# stay. SSH_TTY is how a program knows, and then sends what you copy to the terminal. jcode also draws less often
# then (12 times a second), which JCODE_PERF_TIER sets back to 30. (Later tabs: remember.sh hook.)
if [ -z "${SSH_TTY:-}" ] && t=$(tty); then export SSH_TTY=$t; fi
export JCODE_PERF_TIER="${JCODE_PERF_TIER:-reduced}"

case "$agent" in
  claude)
    # Claude Code asks once whether you trust a folder. Yes for a repository you named in REPOS.
    if [ "$trusted" = true ]; then
      f=$HOME/.claude.json
      [ -s "$f" ] || echo '{}' >"$f"
      jq --arg d "$PWD" '.projects[$d].hasTrustDialogAccepted = true' "$f" >"$f.new" && mv "$f.new" "$f"
    fi
    claude ${task:+-- "$task"}
    ;;
  jcode)
    # Rex shows images, but jcode does not know that and draws blocks. With this it asks the terminal. Your own
    # value stays. (A tab opened later gets it from the login shell: remember.sh hook.)
    export JCODE_MERMAID_PICKER_PROBE="${JCODE_MERMAID_PICKER_PROBE:-1}"
    helper=""
    if [ -n "${REX_BLOCK:-}" ]; then
      jcode_begin >/dev/null 2>&1 &
      helper=$!
    fi
    jcode
    # It may still be waiting to type the task, and must not type it into what runs here next.
    [ -z "$helper" ] || { kill "$helper" && wait "$helper"; } 2>/dev/null
    ;;
esac
shell
