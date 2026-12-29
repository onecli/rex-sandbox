#!/bin/sh
# Another provider than Boat: a pretend one, Cove, in a copy of the program that has no Boat file. Checks that the
# screens call it by its name, that a new sandbox and one of an older version get Cove's own calls, that the watcher
# stops the sandbox with them, and that nothing outside providers/ names Boat. Makes no sandbox and reaches nothing outside.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() {
  echo "FAIL ($1): ${2:-}" >&2
  exit 1
}

# Two words stay: the provider you get when you name none, and the setting that only Boat's file reads.
left=$(cd "$here" && grep -rniE 'boat' bin sandbox | grep -vE '^[^:]*:[0-9]*:[[:space:]]*#' | sed 's/BOAT_ENVIRONMENT//; s/REX_SANDBOX_PROVIDER:-boat//' | grep -i boat || true)
[ -z "$left" ] || fail "Boat outside providers/" "$left"
echo "ok (nothing outside providers/ names Boat, comments aside)"

t=$tmp/tree
mkdir -p "$t/providers/cove" "$tmp/state/sessions" "$tmp/home/.config/rex-sandbox" "$tmp/bin"
cp -R "$here/bin" "$here/sandbox" "$t/"
cat >"$t/providers/cove.sh" <<'EOF'
PROVIDER_NAME=Cove
PROVIDER_USER=user
PROVIDER_BILLING='https://cove\.test/pay[a-z/]*'
provider_info() { echo "awake 127.0.0.1 22"; }
EOF
cat >"$t/providers/cove/inside.sh" <<'EOF'
self_id() { echo cove_1; }
self_stop() { echo "stop $1" >>"$HOME/calls"; }
self_extend() { echo "extend $1 $2" >>"$HOME/calls"; }
EOF
cat >"$t/providers/cove/visits.sh" <<'EOF'
link_traffic() { TRAFFIC=0; echo visits >>"$HOME/calls"; }
EOF

in_program() { # <commands run with the program's functions>
  T=$tmp TREE=$t REX_SANDBOX_HOME=$tmp/state REX_SANDBOX_PROVIDER=cove bash -c '. "$TREE/bin/rex-sandbox" || exit 1
    '"$1"
}

[ "$(in_program 'billing_url "No plan. Pay at https://cove.test/pay/now, please"')" = https://cove.test/pay/now ] || fail billing "its billing page is not found"
[ -z "$(in_program 'billing_url "See https://boat.dev/dashboard?tab=billing"')" ] || fail billing "a Boat page is offered"
[ -z "$(in_program 'PROVIDER_BILLING=""; billing_url "See https://cove.test/pay"')" ] || fail billing "a page is offered with no pattern"
echo "ok (its billing page, and none when it has none)"

echo '1000 start' >"$tmp/state/sessions/demo.waking"
in_program 'now_ms() { echo 9000; }
  wake_view demo >"$T/screen" & p=$!
  for _ in $(seq 100); do [ ! -s "$T/screen" ] || break; sleep 0.1; done; sleep 0.5; kill $p; wait $p 2>/dev/null; true' 2>/dev/null
grep -q 'Cove starts the sandbox' "$tmp/screen" || fail "the wake" "$(cat "$tmp/screen")"
echo "ok (the steps of a wake call it by its name)"

in_program 'ensure_key; mkdir -p "$T/work"; pack_files "$T/work"' >/dev/null || fail pack "it could not be built"
openssl base64 -d -A <"$tmp/work/pack" | tar -xzf - -C "$tmp/home"
c=$tmp/home/.config/rex-sandbox
grep -q cove_1 "$c/provider.sh" || fail pack "Cove's calls are not in it"
echo "ok (the first command brings its calls)"

# watch <home> <watcher>: runs it with nothing going on, until it stops the sandbox. Only its two minutes after a stop
# are cut short.
printf '#!/bin/sh\n[ "$1" != 120 ] || set -- 1\nexec /bin/sleep "$@"\n' >"$tmp/bin/sleep"
printf '#!/bin/sh\necho "{}"\n' >"$tmp/bin/rex"
chmod +x "$tmp/bin/"*
watch() {
  env -i HOME="$1" PATH="$tmp/bin:$PATH" CGROUPS="$tmp/none" EVERY=1 IDLE_AFTER=2 CLOSE_AFTER=9999 TTL=60 \
    bash "$2" >"$tmp/watch.out" 2>&1 &
  p=$!
  for _ in $(seq 30); do ! grep -q '^stop' "$1/calls" 2>/dev/null || break; sleep 1; done
  kill "$p" 2>/dev/null || true
  wait "$p" 2>/dev/null || true
  grep -qx 'stop cove_1' "$1/calls" || fail watcher "$(cat "$tmp/watch.out" "$1/.local/state/rex-sandbox/watch.log")"
}
watch "$tmp/home" "$c/rex-sandbox-watch"
echo "ok (an idle sandbox stops itself with its calls)"

# A sandbox of an older version: its setup is over, and it has neither of the provider's two files. The update runs in
# a pretend home, with a sudo that keeps the watcher it is given and notes what is there when the watcher starts again.
old=$tmp/older
mkdir -p "$old/.config/rex-sandbox" "$tmp/inside"
touch "$old/.config/rex-sandbox/setup-ok"
echo '{"name":"demo","id":"cove_1"}' >"$tmp/state/sessions/demo.json"
cat >"$tmp/inside/sudo" <<'EOF'
#!/bin/sh
case "$*" in
  "-n install -m 755 "*) cp "$5" "$HOME/watcher" ;;
  "-n systemctl restart rex-sandbox-watch") (cd "$HOME/.config/rex-sandbox" && ls provider.sh visits.sh activity.sh) >"$HOME/at-restart" 2>&1 ;;
  *) echo "sudo $*" >&2; exit 1 ;;
esac
EOF
printf '#!/bin/sh\necho running\n' >"$tmp/inside/systemctl"
chmod +x "$tmp/inside/"*
in_program 'provider_run() { printf "%s" "$4" | env HOME="$T/older" PATH="$T/inside:$PATH" bash -c "$3"; }
  cmd_refresh demo' >"$tmp/refresh.out" 2>&1 || fail update "$(cat "$tmp/refresh.out")"
[ "$(sort "$old/at-restart" 2>/dev/null | tr '\n' ' ')" = "activity.sh provider.sh visits.sh " ] ||
  fail update "when the watcher starts again there is: $(cat "$old/at-restart" "$tmp/refresh.out" 2>&1)"
watch "$old" "$old/watcher"
grep -qx visits "$old/calls" || fail update "the watcher does not ask for visits"
echo "ok (a sandbox of an older version gets both files before its watcher starts again, and the watcher uses them)"
