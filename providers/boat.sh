# shellcheck shell=bash
# The Boat provider (https://boat.dev). Sourced by bin/rex-sandbox.
#
# A provider is the handful of calls rex-sandbox needs from a sandbox service. To add another service, write a
# file beside this one with the same functions and set REX_SANDBOX_PROVIDER to its name.
#
#   provider_check                                    0 when the CLI is there and signed in, else says why
#   provider_create <name> <idfile>                   make a sandbox, write its id to <idfile> as soon as it is
#                                                     known, print the id once the provider calls it ready.
#                                                     Nothing goes in with the create: rex-sandbox sends its
#                                                     files with its first provider_run
#   provider_info <id>                                print "<awake|asleep|gone|busy> <host> <port>"
#   provider_run <id> <seconds> <script> [input]      run a bash script inside, print its output. [input] is
#                                                     one line of base64 the script finds on its standard
#                                                     input. It may be called as soon as the id is known:
#                                                     the answer comes when the sandbox can run it, or the
#                                                     call fails and is tried again
#   provider_wake <id>                                0 once the sandbox is awake, waits out a stop in progress.
#                                                     Asked of a sandbox that is awake it changes nothing
#   provider_stop <id> / provider_delete <id>         these three print the provider's reason when they fail
#   provider_states                                   print "<id> <awake|asleep|busy>" for every sandbox
#   provider_named                                    print "<id> <name>" for every sandbox of yours that
#                                                     rex-sandbox made, not for those of your teammates
#   provider_delete_hint <id>                         print the provider's own command that deletes a sandbox
#
#   PROVIDER_ICON                                     optional: a mark put before a session's name in the Rex app
#   PROVIDER_NAME                                     optional: what the screens call it. Without it: the file's name
#   PROVIDER_BILLING                                  optional: a pattern (grep -E and perl) of the address of its
#                                                     billing page, for the reasons that name it: B then opens it
#   PROVIDER_KEEPS                                    optional: for how long it keeps a sandbox that is stopped,
#                                                     in words, for the note of a session that is put away
#
# Nothing secret may go through provider_create or provider_run: Boat can keep what commands print.
# $STATE (rex-sandbox's own folder) is there for a small note of the provider's own.
#
# Two files in the folder of the same name, boat/, run inside the sandbox. inside.sh: how a sandbox finds its own
# id, stops itself and moves its stop timer. visits.sh, optional: who uses a demo's link. For that a sandbox needs Boat's own sign-in, which Boat limits to that one sandbox: it cannot
# see or touch your other sandboxes, your environments or your keys.

# shellcheck disable=SC2034 # bin/rex-sandbox reads it
PROVIDER_ICON='⛵'
# shellcheck disable=SC2034
PROVIDER_NAME=Boat
# shellcheck disable=SC2034
PROVIDER_BILLING='https://boat\.dev/[A-Za-z0-9/?=&%._-]*billing[A-Za-z0-9/?=&%._-]*'
# shellcheck disable=SC2034
PROVIDER_KEEPS='14 days'

export BOAT_NO_UPDATE=1
# The account inside a Boat sandbox.
# shellcheck disable=SC2034
PROVIDER_USER=user
BOAT_ENV_DEFAULT=rex-sandbox
# Said when Boat refuses to make or change the environment, as it does for an API key that can do less.
BOAT_ENV_HINT="With a Boat key that may not do that, make an environment yourself and name it in BOAT_ENVIRONMENT (README: A narrow Boat key)."

_boat_state() {
  case "$1" in
    ready | idle | running) echo awake ;;
    stopped | archived) echo asleep ;;
    "" | null) echo gone ;;
    *) echo busy ;;
  esac
}

# The Boat environment new sandboxes start from. By default one of rex-sandbox's own, made the first time:
# it passes Boat's sign-in for the sandbox and nothing else of yours (no GitHub access, no secrets, no agent
# logins). `boat new --no-env` would not do: it withholds that sign-in too, and the sandbox could never stop
# itself. Name an environment of yours in REX_SANDBOX_BOAT_ENVIRONMENT to get its repos, variables or logins
# in every sandbox. It needs `boat env set <name> --boat-credentials true`.
_boat_environment() {
  local name=${REX_SANDBOX_BOAT_ENVIRONMENT:-} have out
  if [ -n "$name" ]; then echo "$name"; return 0; fi
  name=$BOAT_ENV_DEFAULT
  if [ -f "$STATE/boat-environment" ]; then echo "$name"; return 0; fi
  have=$(boat env list --json 2>/dev/null | jq -r --arg n "$name" '.environments[]? | select(.name == $n) | .name')
  if [ -z "$have" ]; then
    out=$(boat env new "$name" --json 2>&1) || {
      echo "could not make the Boat environment $name: $(printf '%s' "$out" | jq -r '.error // empty' 2>/dev/null | head -1) $BOAT_ENV_HINT" >&2
      return 1
    }
  fi
  out=$(boat env set "$name" --safe-for-third-parties false --github false --secrets false \
    --agents-credentials false --boat-credentials true --json 2>&1) ||
    { echo "could not set up the Boat environment $name: $(printf '%s' "$out" | jq -r '.error // empty' 2>/dev/null | head -1) $BOAT_ENV_HINT" >&2; return 1; }
  date -u +%Y-%m-%dT%H:%M:%SZ >"$STATE/boat-environment"
  echo "$name"
}

provider_check() {
  command -v boat >/dev/null 2>&1 || { echo "the boat command is missing. Install it from https://boat.dev"; return 1; }
  boat list --json >/dev/null 2>&1 || { echo "boat is not signed in. Run: boat login"; return 1; }
}

provider_create() {
  local name=$1 idfile=$2 environment
  environment=$(_boat_environment 2>"$idfile.err") || return 0
  local args=(--environment "$environment" --type "${REX_SANDBOX_SIZE:-small}" --name "rex-sandbox-$name"
    --label rex-sandbox=1 --ttl "${REX_SANDBOX_TTL:-1800}" --json)
  [ -n "${REX_SANDBOX_IMAGE:-}" ] && args+=(--from "$REX_SANDBOX_IMAGE")
  _boat_new "$idfile" "${args[@]}"
  # The note that rex-sandbox's own environment was made says nothing about the Boat account or organization
  # it was made in, and the environment can be deleted. When Boat does not know it: make it, and try once more.
  if [ ! -s "$idfile" ] && [ -z "${REX_SANDBOX_BOAT_ENVIRONMENT:-}" ] &&
    grep -qi 'no environment named' "$idfile.err" 2>/dev/null; then
    rm -f "$STATE/boat-environment"
    _boat_environment >/dev/null 2>"$idfile.err" || return 0
    # Said, because it can also mean that you are in another account than you think.
    say "made the environment $BOAT_ENV_DEFAULT in the Boat account or organization you are in now"
    _boat_new "$idfile" "${args[@]}"
  fi
  return 0
}

# One "boat new": the id goes to <idfile> as soon as it is known, a refusal to <idfile>.err.
_boat_new() { # idfile [arguments of boat new...]
  local idfile=$1 line ev id
  shift
  boat new "$@" 2>"$idfile.err" | while IFS= read -r line; do
    read -r ev id <<EOF
$(printf '%s' "$line" | jq -r '"\(.event // "-") \(.id // "")"' 2>/dev/null)
EOF
    # Boat says why it refused on standard output, as one more event. (The folder may be gone already when
    # a start is cut off and undone, hence the quiet writes.)
    [ "$ev" = error ] && printf '%s' "$line" | jq -r '.error // .code // "boat refused"' 2>/dev/null >>"$idfile.err"
    [ -n "$id" ] && [ ! -s "$idfile" ] && printf '%s' "$id" 2>/dev/null >"$idfile"
    [ "$ev" = ready ] && echo "$id"
  done 2>/dev/null
  return 0
}

provider_info() {
  local out state ep
  out=$(boat info "$1" --json 2>/dev/null) || { echo "gone - -"; return 0; }
  state=$(printf '%s' "$out" | jq -r '(.sandbox // .).state // empty')
  ep=$(printf '%s' "$out" | jq -r '(.sandbox // .).sshEndpoint // empty')
  if [ -n "$ep" ]; then echo "$(_boat_state "$state") ${ep%:*} ${ep##*:}"; else echo "$(_boat_state "$state") - -"; fi
}

# The script travels as base64 inside one command. The input is base64 already and travels beside it as it
# is, not wrapped a second time, which keeps the first command (the files for a new sandbox) a third smaller.
provider_run() {
  local id=$1 secs=$2 input=${4:-} b64 out from="</dev/null"
  b64=$(printf '%s' "$3" | base64 | tr -d '\n')
  case "$input" in *[!A-Za-z0-9+/=]*) return 1 ;; esac
  [ -z "$input" ] || from="<<<$input"
  out=$(boat exec "$id" --timeout "$secs" --json -- bash -lc \
    "f=\$(mktemp); echo $b64 | base64 -d > \$f; bash -l \$f $from; rc=\$?; rm -f \$f; exit \$rc" 2>/dev/null)
  printf '%s' "$out" | jq -r '.stdout // empty' 2>/dev/null
  [ "$(printf '%s' "$out" | jq -r '.exitCode // 1' 2>/dev/null)" = 0 ]
}

# Boat's own reason for a refusal, from its JSON answer.
_boat_why() { printf '%s\n' "$1" | jq -r 'select(type == "object" and .error != null) | .error' 2>/dev/null | head -1; }

# Boat refuses to resume a sandbox that is still stopping, so wait for the stop to finish first.
provider_wake() {
  local i out
  # shellcheck disable=SC2034
  for i in $(seq 1 20); do
    out=$(boat resume "$1" --json 2>&1) && return 0
    printf '%s' "$out" | grep -q sandbox_stopping || { _boat_why "$out"; return 1; }
    sleep 1
  done
  echo "it is still stopping"
  return 1
}
provider_stop() {
  local out
  out=$(boat stop "$1" --json 2>&1) || { _boat_why "$out"; return 1; }
}
provider_delete() {
  local out
  out=$(boat delete "$1" --yes --json 2>&1) || { _boat_why "$out"; return 1; }
}

provider_states() {
  boat list --all --json 2>/dev/null | jq -r '(.sandboxes // .)[]? | "\(.id) \(.state)"' | while read -r id state; do
    echo "$id $(_boat_state "$state")"
  done
}

# In an organization Boat lists your teammates' sandboxes too, with "view" or "use" as your access to them.
provider_named() {
  boat list --all --json 2>/dev/null |
    jq -r '(.sandboxes // .)[]? | select((.access // "owner") == "owner") |
      select((.name // "") | startswith("rex-sandbox-")) | "\(.id) \(.name)"'
}

provider_delete_hint() { echo "boat delete $1 --yes"; }
