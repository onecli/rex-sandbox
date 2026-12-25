# shellcheck shell=bash
# The Boat provider (https://boat.dev). Sourced by bin/rex-sandbox.
#
# A provider is the handful of calls rex-sandbox needs from a sandbox service. To add another service, write a
# file beside this one with the same functions and set REX_SANDBOX_PROVIDER to its name.
#
#   provider_check                                    0 when the CLI is there and signed in, else says why
#   provider_create <name> <setup> <idfile> <f>...    make a sandbox, write its id to <idfile> as soon as it is
#                                                     known, print the id once the sandbox is ready.
#                                                     Each <f> is "path-in-sandbox=local-file"
#   provider_info <id>                                print "<awake|asleep|gone|busy> <host> <port>"
#   provider_run <id> <seconds> <script>              run a bash script inside, print its output
#   provider_wake <id> / provider_stop <id> / provider_delete <id>
#   provider_states                                   print "<id> <awake|asleep|busy>" for every sandbox
#
# Nothing secret may go through provider_create or provider_run: Boat can keep what commands print.

export BOAT_NO_UPDATE=1
# The account inside a Boat sandbox.
# shellcheck disable=SC2034
PROVIDER_USER=user

_boat_state() {
  case "$1" in
    ready | idle | running) echo awake ;;
    stopped | stopping | archived) echo asleep ;;
    "" | null) echo gone ;;
    *) echo busy ;;
  esac
}

provider_check() {
  command -v boat >/dev/null 2>&1 || { echo "the boat command is missing. Install it from https://boat.dev"; return 1; }
  boat list --json >/dev/null 2>&1 || { echo "boat is not signed in. Run: boat login"; return 1; }
}

provider_create() {
  local name=$1 setup=$2 idfile=$3 f line ev id
  shift 3
  local args=(--type "${REX_SANDBOX_SIZE:-small}" --name "rex-sandbox-$name" --label rex-sandbox=1
    --ttl "${REX_SANDBOX_TTL:-1800}" --setup-file "$setup" --json)
  # By default a sandbox gets none of your Boat account's stored secrets: the vault is where secrets live.
  # Name a Boat environment only when you want its repos and settings in every sandbox.
  if [ -n "${REX_SANDBOX_BOAT_ENVIRONMENT:-}" ]; then
    args+=(--environment "$REX_SANDBOX_BOAT_ENVIRONMENT")
  else
    args+=(--no-env)
  fi
  for f in "$@"; do args+=(--file "$f"); done
  [ -n "${REX_SANDBOX_IMAGE:-}" ] && args+=(--from "$REX_SANDBOX_IMAGE")
  boat new "${args[@]}" 2>"$idfile.err" | while IFS= read -r line; do
    read -r ev id <<EOF
$(printf '%s' "$line" | jq -r '"\(.event // "-") \(.id // "")"' 2>/dev/null)
EOF
    [ -n "$id" ] && [ ! -s "$idfile" ] && printf '%s' "$id" >"$idfile"
    [ "$ev" = ready ] && echo "$id"
  done
  return 0
}

provider_info() {
  local out state ep
  out=$(boat info "$1" --json 2>/dev/null) || { echo "gone - -"; return 0; }
  state=$(printf '%s' "$out" | jq -r '(.sandbox // .).state // empty')
  ep=$(printf '%s' "$out" | jq -r '(.sandbox // .).sshEndpoint // empty')
  if [ -n "$ep" ]; then echo "$(_boat_state "$state") ${ep%:*} ${ep##*:}"; else echo "$(_boat_state "$state") - -"; fi
}

provider_run() {
  local id=$1 secs=$2 b64 out
  b64=$(printf '%s' "$3" | base64 | tr -d '\n')
  out=$(boat exec "$id" --timeout "$secs" --json -- bash -lc \
    "f=\$(mktemp); echo $b64 | base64 -d > \$f; bash -l \$f </dev/null; rc=\$?; rm -f \$f; exit \$rc" 2>/dev/null)
  printf '%s' "$out" | jq -r '.stdout // empty' 2>/dev/null
  [ "$(printf '%s' "$out" | jq -r '.exitCode // 1' 2>/dev/null)" = 0 ]
}

provider_wake() { boat resume "$1" --json >/dev/null 2>&1; }
provider_stop() { boat stop "$1" --json >/dev/null 2>&1; }
provider_delete() { boat delete "$1" --yes --json >/dev/null 2>&1; }

provider_states() {
  boat list --all --json 2>/dev/null | jq -r '(.sandboxes // .)[]? | "\(.id) \(.state)"' | while read -r id state; do
    echo "$id $(_boat_state "$state")"
  done
}
