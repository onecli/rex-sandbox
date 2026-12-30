#!/bin/sh
# What the agents of a sandbox are doing, as sandbox/agents.sh reads it: the real script, in a pretend home folder with
# pretend terminals. (test/sidebar.sh takes its answer as given.)
#
#   sh test/agents.sh
here=$(cd "$(dirname "$0")/.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is missing"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/rex-sandbox-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
H=$T/home
J=$H/.jcode
mkdir -p "$T/bin" "$T/proc/11" "$T/proc/12" "$T/proc/13" "$T/proc/14" "$H/.config/rex-sandbox" \
  "$J/active_pids" "$J/streaming_pids" "$J/sessions" "$H/shop" "$H/trees/cart"

# Four login shells: two with jcode, one with Claude Code, and one that Rex did not make. And a program that is no shell.
cat >"$T/bin/ps" <<'EOF'
#!/bin/sh
echo "11 pts/0 Ss+
12 pts/1 Ss+
13 pts/2 Ss+
14 pts/3 Ss+
15 pts/0 Sl+
16 ? Ss"
EOF
chmod +x "$T/bin/ps"
printf 'A=1\0REX_BLOCK=block:one\0B=2\0' >"$T/proc/11/environ"
printf 'REX_BLOCK=block:two\0' >"$T/proc/12/environ"
printf 'REX_BLOCK=block:three\0' >"$T/proc/13/environ"
printf 'A=1\0' >"$T/proc/14/environ"
{
  printf 'block:one\037boot\037%s/shop\037jcode\037session_busy\037\n' "$H"
  printf 'block:two\037boot\037%s/trees/cart\037jcode\037session_quiet\037\n' "$H"
  printf 'block:three\037boot\037%s\037claude\037abc-1\037--model opus\n' "$H"
  printf 'block:closed\037boot\037%s\037jcode\037session_closed\037\n' "$H"
} >"$H/.config/rex-sandbox/open"

# One at work, a helper of it that is on no terminal, and one that jcode took off its list with its question still open.
: >"$J/active_pids/session_busy"
: >"$J/active_pids/session_helper"
: >"$J/streaming_pids/session_busy"
echo '{"parent_id": null, "messages": [{"role": "assistant", "content": [{"type": "text", "text": "old words"}]}]}' >"$J/sessions/session_busy.json"
# What came after is in the journal. A line that was cut short is left out, and the last words are not a tool's.
{
  echo '{"append_messages": [{"role": "assistant", "content": [{"type": "text", "text": "new words"}, {"type": "tool_use"}]}]}'
  echo '{"append_messages": [{"role": "user", "content": [{"type": "tool_result"}]}, {"role": "assistant", "content": [{"type": "tool_use"}]}]}'
  printf '{"append_mess'
} >"$J/sessions/session_busy.journal.jsonl"
echo '{"parent_id": "session_busy", "messages": [{"role": "assistant", "content": "May I?"}]}' >"$J/sessions/session_helper.json"
# (printf, because sh's echo makes a line of the two characters \n.)
printf '%s\n' '{"messages": [{"role": "assistant", "content": [{"type": "text", "text": "Go on?\n\n"}]}]}' >"$J/sessions/session_quiet.json"

git_in() { git -C "$1" -c init.defaultBranch=main init -q && git -C "$1" checkout -q -b "$2" && git -C "$1" remote add origin "$3"; }
git_in "$H/shop" fix-cart https://github.com/acme/shop.git
git_in "$H/trees/cart" new-cart git@github.com:acme/cart.git

out=$(env HOME="$H" PROC="$T/proc" "PATH=$T/bin:$PATH" bash "$here/sandbox/agents.sh" 2>"$T/err") || { echo "FAIL: $(cat "$T/err")"; exit 1; }
is() { # <what> <jq> <the answer>
  got=$(printf '%s' "$out" | jq -r "$2" 2>&1 | sed "s|$H|~|g")
  [ "$got" = "$3" ] || { printf 'FAIL (%s)\n  got  %s\n  want %s\n' "$1" "$got" "$3"; exit 1; }
  echo "ok ($1)"
}
is "the terminals that are open, and who is in each" '[.terms[] | "\(.block) \(.tty) \(.dir) \(.kind) \(.sid)"] | join(", ")' \
  'block:one pts/0 ~/shop jcode session_busy, block:two pts/1 ~/trees/cart jcode session_quiet, block:three pts/2 ~ claude abc-1'
is "which agents are at work, with the helper and its boss, and one that jcode took off its list" \
  '[.agents[] | "\(.id) \(.busy) \(.parent)"] | join(", ")' \
  'session_busy true null, session_helper false session_busy, session_quiet false null'
is "the last words: from the journal first, and not a tool's" '[.agents[].last] | join(" | ")' 'new words | May I? | Go on?'
is "what is checked out, by either way of writing its address" '[.repos[] | join(" ")] | join(", ")' \
  'acme/shop fix-cart ~/shop, acme/cart new-cart ~/trees/cart'

out=$(env HOME="$T/nobody" PROC="$T/none" "PATH=$T/bin:$PATH" bash "$here/sandbox/agents.sh" 2>/dev/null)
is "a sandbox with nothing in it" 'tojson' '{"terms":[],"agents":[],"repos":[]}'
