#!/bin/sh
# When a sandbox's vault session ends (keep_vault_sessions in bin/rex-sandbox). The provider, OneCLI and the clock are
# pretend ones. Makes no sandbox and reaches nothing.
#
#   sh test/vault.sh
here=$(cd "$(dirname "$0")/.." && pwd)
command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is missing"; exit 1; }
fail() { printf 'FAIL (%s)\n  got  %s\n  want %s\n' "$1" "$2" "$3"; exit 1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/rex-sandbox-test.XXXXXX")
trap 'rm -rf "$T"' EXIT
export T
mkdir -p "$T/bin" "$T/state/sessions"
cat >"$T/bin/onecli" <<'EOF'
#!/bin/sh
echo "$*" >>"$T/calls"
case "$3" in slow) sleep 2; echo '{"error": "no answer", "code": "NETWORK"}' >&2; exit 1 ;; esac
exit "$(cat "$T/answer" 2>/dev/null || echo 0)"
EOF
chmod +x "$T/bin/onecli"
echo '{"name": "api", "id": "bx_1", "onecli_session": "s1"}' >"$T/state/sessions/api.json"

# round <the provider's states> <the time>
round() {
  THERE=$1 CLOCK=$2 HERE="$here" REX_SANDBOX_HOME="$T/state" REX_SANDBOX_ONECLI="$T/bin/onecli" bash -c '
    . "$HERE/bin/rex-sandbox" help >/dev/null || exit 1
    provider_states() { printf "%s\n" "$THERE"; }
    date() { echo "$CLOCK"; }
    keep_vault_sessions' 2>"$T/err"
  RC=$?
}
calls() { [ ! -f "$T/calls" ] || tr '\n' ',' <"$T/calls"; rm -f "$T/calls"; }
is() { [ "$2" = "$3" ] || fail "$1" "$2" "$3"; echo "ok ($1)"; }
note() { cat "$T/state/sessions/api.until" 2>/dev/null; }

round "bx_1 awake" 1000
is "awake: eight hours from now" "$(calls)$(note)" "sessions extend s1 --for 8h --json,s1 awake 29800"
round "bx_1 awake" 15000
is "more than half of it is left: nothing is asked" "$(calls)" ""
round "bx_1 awake" 15500
is "less than half: moved on" "$(calls)$(note)" "sessions extend s1 --for 8h --json,s1 awake 44300"
round "bx_1 busy" 15560
round "" 15600
is "on its way to sleep, or the provider does not answer: left as it is" "$(calls)$(note)" "s1 awake 44300"
round "bx_1 asleep" 16000
is "asleep: half an hour" "$(calls)$(note)" "sessions extend s1 --for 30m --json,s1 asleep 17800"
round "bx_1 asleep" 17000
is "still asleep: it runs out, and is not moved on" "$(calls)" ""
round "bx_1 awake" 17060
is "awake again in time: eight hours" "$(calls)" "sessions extend s1 --for 8h --json,"
echo 1 >"$T/answer"
round "bx_1 asleep" 18000
is "OneCLI cannot be reached: noted as it was" "$(calls)$(note)" "sessions extend s1 --for 30m --json,s1 awake 45860"
is "and said, for the helper's log" "$RC $(cat "$T/err")" "1 rex-sandbox: the end of the vault session s1 (api) could not be moved: OneCLI gave no reason"
rm -f "$T/answer"
round "bx_1 asleep" 18060
is "and asked again in the next round" "$(calls)$(note)" "sessions extend s1 --for 30m --json,s1 asleep 19860"
echo 4 >"$T/answer"
round "bx_1 awake" 20000
is "it is over" "$(calls)$(note)" "sessions extend s1 --for 8h --json,s1 over 0"
round "bx_1 awake" 20060
is "one that is over is not asked for again" "$(calls)" ""
rm -f "$T/answer"
echo '{"name": "api", "id": "bx_1", "onecli_session": "s2"}' >"$T/state/sessions/api.json"
round "bx_1 awake" 20120
is "a wake gave it a new one: that one is kept" "$(calls)$(note)" "sessions extend s2 --for 8h --json,s2 awake 48920"
# "a" comes before "api", and "b" after it. Two that are slow to fail, one after the other, would take 4 seconds.
for n in a b; do echo "{\"name\": \"$n\", \"id\": \"bx_$n\", \"onecli_session\": \"slow\"}" >"$T/state/sessions/$n.json"; done
rm -f "$T/state/sessions/api.until"
t0=$(date +%s)
round "$(printf 'bx_a awake\nbx_1 awake\nbx_b awake')" 20180
[ $(($(date +%s) - t0)) -lt 4 ] || fail "two that are slow to fail" "one after the other" "side by side"
is "they hold up no other, and are said" "$RC $(note) $(grep -c 'no answer' "$T/err")" "1 s2 awake 48980 2"
rm -f "$T/state/sessions/a.json" "$T/state/sessions/b.json" "$T/calls"
export REX_SANDBOX_VAULT_HOURS=2
rm -f "$T/state/sessions/api.until"
round "bx_1 awake" 30000
is "VAULT_HOURS" "$(calls)" "sessions extend s2 --for 2h --json,"
for h in 0 2161 1.5 never; do
  if REX_SANDBOX_HOME="$T/state" REX_SANDBOX_VAULT_HOURS=$h bash "$here/bin/rex-sandbox" help >/dev/null 2>&1; then
    fail "VAULT_HOURS=$h" "taken" "refused"
  fi
done
echo "ok (hours that OneCLI would not take are refused)"
# as <bash>: runs it in rex-sandbox as it is read.
as() { HERE="$here" REX_SANDBOX_HOME="$T/state" REX_SANDBOX_ONECLI="$T/bin/onecli" bash -c '. "$HERE/bin/rex-sandbox"; '"$1"; }
as 'start_vault_session web "$T"; wait "$VS_PID"'
is "a new session has its end from the start" "$(calls | grep -o -e '--for [^ ]*' -e '--no-expiry')" "--for 2h"
case "$(as 'declare -f cmd_wake')" in
  *'vault --round'*) echo "ok (a wake asks for a round)" ;;
  *) fail "a wake" "asks for no round" "vault --round" ;;
esac
