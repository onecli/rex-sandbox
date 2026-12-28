#!/bin/sh
# What `rex-sandbox doctor` calls a leftover, with a pretend Boat, a pretend OneCLI and a pretend home. In a
# Boat organization `boat list` shows your teammates' sandboxes too: those are not yours to delete.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# The program looks in ~/.local/bin before anywhere else.
bin=$tmp/home/.local/bin
mkdir -p "$bin" "$tmp/home/.config/rex-sandbox/sessions"

cat >"$bin/boat" <<'EOF'
#!/bin/sh
[ "$1" = list ] || exit 1
cat <<'JSON'
{"sandboxes":[
{"id":"bx_known","name":"rex-sandbox-here","state":"idle","access":"owner"},
{"id":"bx_mine","name":"rex-sandbox-left","state":"stopped","access":"owner"},
{"id":"bx_view","name":"rex-sandbox-hers","state":"stopped","access":"view"},
{"id":"bx_use","name":"rex-sandbox-shared","state":"idle","access":"use"},
{"id":"bx_plain","name":"rex-sandbox-plain","state":"stopped"},
{"id":"bx_other","name":"something-else","state":"idle","access":"owner"}]}
JSON
EOF
printf '#!/bin/sh\necho "[]"\n' >"$bin/onecli"
chmod +x "$bin/boat" "$bin/onecli"
echo '{"name":"here","id":"bx_known","onecli_session":"s_1"}' >"$tmp/home/.config/rex-sandbox/sessions/here.json"

out=$(env -i HOME="$tmp/home" PATH="$bin:$PATH" REX_SANDBOX_REX=none "$here/bin/rex-sandbox" doctor 2>&1) || true

listed() { printf '%s\n' "$out" | grep -q "($1) belongs to no session here.*boat delete $1 --yes"; }
fail() {
  printf '%s\n' "$out"
  echo "FAIL: $*" >&2
  exit 1
}

listed bx_mine || fail "a leftover of your own is not listed"
echo "ok: a leftover of your own is listed"
listed bx_plain || fail "a sandbox is not listed when Boat does not say whose it is"
echo "ok: so is one when Boat does not say whose it is"
for id in bx_view bx_use; do
  case "$out" in *"$id"*) fail "a teammate's sandbox ($id) is listed" ;; esac
done
echo "ok: a teammate's sandbox is not, private or shared"
for id in bx_known bx_other; do
  case "$out" in *"$id"*) fail "$id is listed" ;; esac
done
echo "ok: nor one with a session here, nor one rex-sandbox did not make"
