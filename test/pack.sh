#!/bin/sh
# Builds the first command of a new session the way `new` does, with a pretend `boat` that only measures
# what it is given, and checks what travels in it. That command has to stay small: over about 8.8 KB it took
# a quarter of a second longer to reach a far sandbox, so the two sandbox scripts are sent without their
# comment lines (lean in bin/rex-sandbox). Checks that the copies that are sent still parse, that they have
# every line of the originals that is not a comment, in order, that the lines of a heredoc are whole, that
# your own setup is sent as it is, and that the command stays under 7.5 KB.
# Makes no sandbox, reaches nothing outside and changes nothing in your own config.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
limit=7500
c=.config/rex-sandbox

fail() {
  echo "FAIL ($1): $2" >&2
  exit 1
}

# build <label> <custom setup or "">: the command's size lands in $tmp/<label>.size, the files in $tmp/<label>
build() {
  mkdir -p "$tmp/$1" "$tmp/$1.work" "$tmp/state"
  HERE=$here OUT=$tmp/$1.size WORK=$tmp/$1.work REX_SANDBOX_HOME=$tmp/state REX_SANDBOX_CUSTOM=$2 bash -c '
    . "$HERE/bin/rex-sandbox" || exit 1
    # The pretend boat: it notes the length of the command it is asked to run, and answers like a sandbox.
    boat() {
      local last
      for last; do :; done
      printf "%s" "$last" | wc -c | tr -d " " >"$OUT"
      echo "{\"stdout\":\"a-host-key\",\"exitCode\":0}"
    }
    ensure_key
    # What the lookup from your computer adds: two lines, one with an address and a checksum.
    printf "onecli-amd64 v3.27.0\nrex-linux-amd64.tar.gz https://blob.superlogical.com/releases/rex/1.0.1/rex-linux-amd64.tar.gz %s\n" \
      "$(openssl rand -hex 32)" >"$WORK/current"
    pack_files "$WORK" && first_visit bx_test "$WORK"' || fail "$1" "the first command could not be built"
  [ -s "$tmp/$1.size" ] || fail "$1" "the pretend boat was never called"
  openssl base64 -d -A <"$tmp/$1.work/pack" | tar -xzf - -C "$tmp/$1" || fail "$1" "the pack does not unpack"
}

build plain ""
for f in setup.sh rex-sandbox-watch; do
  bash -n "$tmp/plain/$c/$f" || fail "$f" "the copy that is sent does not parse"
  # The first line says which program runs the file. systemd starts the watcher by it.
  [ "$(head -1 "$tmp/plain/$c/$f")" = "$(head -1 "$here/sandbox/$f")" ] || fail "$f" "the copy that is sent lost its first line"
  grep -v '^[[:space:]]*#' "$here/sandbox/$f" >"$tmp/a"
  grep -v '^[[:space:]]*#' "$tmp/plain/$c/$f" >"$tmp/b"
  cmp -s "$tmp/a" "$tmp/b" || fail "$f" "the copy that is sent lost or changed a line that is not a comment"
  # Heredocs: from a line with << to the line that is their name alone, in capitals.
  sed -n '/<</,/^[A-Z][A-Z]*$/p' "$here/sandbox/$f" >"$tmp/a"
  sed -n '/<</,/^[A-Z][A-Z]*$/p' "$tmp/plain/$c/$f" >"$tmp/b"
  cmp -s "$tmp/a" "$tmp/b" || fail "$f" "the copy that is sent changed a line inside a heredoc"
  [ "$(wc -c <"$tmp/plain/$c/$f")" -lt "$(wc -c <"$here/sandbox/$f")" ] || fail "$f" "the copy that is sent is not smaller"
  echo "ok ($f): $(wc -c <"$here/sandbox/$f" | tr -d ' ') bytes here, $(wc -c <"$tmp/plain/$c/$f" | tr -d ' ') as sent"
done
grep -q '^#!/bin/sh$' "$tmp/plain/$c/setup.sh" || fail setup.sh "the first line of the program it writes is gone"

size=$(cat "$tmp/plain.size")
[ "$size" -le "$limit" ] || fail size "the first command is $size characters, over $limit. Over about 8800 a new session takes a quarter of a second longer"
echo "ok (size): the first command is $size characters, the most is $limit"

build custom "$here/examples/custom.sh"
cmp -s "$here/examples/custom.sh" "$tmp/custom/$c/custom.sh" || fail custom "your own setup did not arrive as it is"
echo "ok (custom): examples/custom.sh is sent as it is, and the first command is then $(cat "$tmp/custom.size") characters"
