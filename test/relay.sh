#!/bin/sh
# Runs the relay (bin/rex-sandbox-relay), the small program that carries one ssh connection to a sandbox,
# against a test service on this computer. Checks that bytes arrive whole and in order both ways, in one
# large piece and in small ones, that it ends when either side does, and that a wrong address ends it with
# a reason. Needs perl, which the relay itself needs. Makes no sandbox and reaches nothing outside.
# (That small packets leave at once cannot be seen on one computer. It was measured against a far sandbox.)
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
relay=$here/bin/rex-sandbox-relay
tmp=$(mktemp -d)
spid=""
trap '[ -z "$spid" ] || kill "$spid" 2>/dev/null; rm -rf "$tmp"' EXIT

fail() {
  echo "FAIL ($case): $*" >&2
  exit 1
}
sum() { shasum -a 256 2>/dev/null || sha256sum; }

# A service on a free port of this computer. What it gets, it sends back. It serves one connection after
# another, and writes its port to a file.
perl -MSocket -MIO::Socket::INET -e '
  my $s = IO::Socket::INET->new(Listen => 5, LocalAddr => "127.0.0.1", LocalPort => 0, ReuseAddr => 1) or die "$!";
  open my $p, ">", "$ARGV[0]/port.tmp" or die; print $p $s->sockport; close $p; rename "$ARGV[0]/port.tmp", "$ARGV[0]/port";
  while (my $c = $s->accept) {
    while (1) { my $n = sysread($c, my $b, 65536); last unless $n; my $o = 0; while ($o < $n) { my $w = syswrite($c, $b, $n - $o, $o); last unless defined $w; $o += $w } }
    close $c;
  }' "$tmp" &
spid=$!
i=0
while [ ! -s "$tmp/port" ]; do
  i=$((i + 1))
  [ "$i" -lt 100 ] || { case=start; fail "the test service did not start"; }
  sleep 0.05
done
port=$(cat "$tmp/port")

case=whole
head -c 3000000 /dev/urandom >"$tmp/blob"
perl "$relay" 127.0.0.1 "$port" <"$tmp/blob" >"$tmp/back"
[ "$(sum <"$tmp/blob")" = "$(sum <"$tmp/back")" ] || fail "3 MB sent through the relay did not come back the same"
echo "ok ($case)"

# One small piece at a time, each answered before the next is sent, as typing is.
case=small-pieces
out=$(perl -e '$| = 1; for my $k ("a" .. "h") { print $k; select(undef, undef, undef, 0.05) }' | perl "$relay" 127.0.0.1 "$port")
[ "$out" = abcdefgh ] || fail "eight keys sent one by one came back as '$out'"
echo "ok ($case)"

# Nothing to send: the relay ends when its input does, and does not wait for more.
case=empty
perl -e 'alarm 20; exec @ARGV' perl "$relay" 127.0.0.1 "$port" </dev/null >"$tmp/none" || fail "with no input the relay did not end by itself"
[ ! -s "$tmp/none" ] || fail "with no input something came out"
echo "ok ($case)"

# The far side goes away first: the relay ends, although its input is still open. (The small program
# around it holds that input open and waits for the relay.)
case=far-side-closes
perl -MIO::Socket::INET -e '
  my $s = IO::Socket::INET->new(Listen => 1, LocalAddr => "127.0.0.1", LocalPort => 0) or die "$!";
  open my $p, ">", "$ARGV[0]/port2.tmp" or die; print $p $s->sockport; close $p; rename "$ARGV[0]/port2.tmp", "$ARGV[0]/port2";
  my $c = $s->accept; syswrite($c, "bye"); close $c;' "$tmp" &
i=0
while [ ! -s "$tmp/port2" ]; do
  i=$((i + 1))
  [ "$i" -lt 100 ] || fail "the second test service did not start"
  sleep 0.05
done
out=$(perl -e '
  pipe(my $r, my $w) or die "$!";
  my $pid = fork;
  if (!$pid) { close $w; open(STDIN, "<&", $r) or die "$!"; exec @ARGV }
  close $r;
  $SIG{ALRM} = sub { kill "TERM", $pid; exit 1 };
  alarm 20;
  waitpid($pid, 0);
  exit($? == 0 ? 0 : 1);' perl "$relay" 127.0.0.1 "$(cat "$tmp/port2")") || fail "the relay did not end when the far side closed"
[ "$out" = bye ] || fail "the far side's last words came back as '$out'"
echo "ok ($case)"

# The far side goes silent, as a sandbox that is stopped does: the relay asks, and ends when it is asleep. It does
# not when the sandbox is awake, and it asks nothing while there are answers.
silent() { # <what the question answers> <seconds to wait at most> [what is sent]: 0 when the relay ended in time
  rm -f "$tmp/port3" "$tmp/asked"
  printf '#!/bin/sh\necho x >>"%s/asked"\necho %s\n' "$tmp" "$1" >"$tmp/ask"
  chmod +x "$tmp/ask"
  perl -MIO::Socket::INET -e '
    my $s = IO::Socket::INET->new(Listen => 1, LocalAddr => "127.0.0.1", LocalPort => 0) or die "$!";
    open my $p, ">", "$ARGV[0]/port3.tmp" or die; print $p $s->sockport; close $p; rename "$ARGV[0]/port3.tmp", "$ARGV[0]/port3";
    alarm 15; my $c = $s->accept; sleep 15;' "$tmp" &
  while [ ! -s "$tmp/port3" ]; do sleep 0.05; done
  perl -e '
    my ($t, $say) = splice(@ARGV, 0, 2); pipe(my $r, my $w) or die "$!";
    my $pid = fork;
    if (!$pid) { close $w; open(STDIN, "<&", $r) or die "$!"; exec @ARGV }
    close $r; syswrite($w, $say) if length $say;
    $SIG{ALRM} = sub { kill "TERM", $pid; exit 1 };
    alarm $t; waitpid($pid, 0); exit 0;' "$2" "${3-hello}" perl "$relay" 127.0.0.1 "$(cat "$tmp/port3")" "$tmp/ask" >/dev/null
}
case=asleep
silent asleep 8 || fail "the relay did not end when the sandbox was asleep"
echo "ok ($case)"
case=asleep-and-nothing-sent
silent asleep 14 "" || fail "the relay did not end when the sandbox was asleep"
echo "ok ($case)"
case=silent-but-awake
! silent awake 6 || fail "the relay ended although the sandbox is awake"
[ -s "$tmp/asked" ] || fail "nothing was asked"
echo "ok ($case)"
case=answers
rm "$tmp/asked"
(printf a; sleep 5) | perl "$relay" 127.0.0.1 "$port" "$tmp/ask" >/dev/null
[ ! -e "$tmp/asked" ] || fail "it asked although the sandbox had answered"
echo "ok ($case)"

# The far side closes while the question is under way: that does not hold up the end.
case=closed-while-asking
printf '#!/bin/sh\nexec sleep 9\n' >"$tmp/ask"
rm -f "$tmp/port3"
perl -MIO::Socket::INET -e '
  my $s = IO::Socket::INET->new(Listen => 1, LocalAddr => "127.0.0.1", LocalPort => 0) or die "$!";
  open my $p, ">", "$ARGV[0]/port3.tmp" or die; print $p $s->sockport; close $p; rename "$ARGV[0]/port3.tmp", "$ARGV[0]/port3";
  my $c = $s->accept; sleep 5;' "$tmp" &
while [ ! -s "$tmp/port3" ]; do sleep 0.05; done
t=$(date +%s)
(printf hello; sleep 7) | perl "$relay" 127.0.0.1 "$(cat "$tmp/port3")" "$tmp/ask" >/dev/null
[ $(($(date +%s) - t)) -le 8 ] || fail "it waited for the question: $(($(date +%s) - t)) s"
echo "ok ($case)"

# A perl without the modules it needs hands over to nc, with the address alone.
case=no-modules
mkdir -p "$tmp/lib" "$tmp/nc"
echo 'die "not here\n";' >"$tmp/lib/Socket.pm"
printf '#!/bin/sh\necho "nc $*"\n' >"$tmp/nc/nc"
chmod +x "$tmp/nc/nc"
out=$(PATH="$tmp/nc:$PATH" perl -I "$tmp/lib" "$relay" 127.0.0.1 22 "$tmp/ask" state x </dev/null)
[ "$out" = "nc 127.0.0.1 22" ] || fail "nc was started as '$out'"
echo "ok ($case)"

# Nobody listens there: the relay ends with a reason and a failure, at once.
case=refused
kill "$spid"
wait "$spid" 2>/dev/null || true
spid=""
if perl -e 'alarm 20; exec @ARGV' perl "$relay" 127.0.0.1 "$port" </dev/null >/dev/null 2>"$tmp/err"; then
  fail "a refused connection was reported as a success"
fi
[ -s "$tmp/err" ] || fail "a refused connection gave no reason"
echo "ok ($case)"

case=no-such-name
if perl -e 'alarm 20; exec @ARGV' perl "$relay" no-such-host.invalid 22 </dev/null >/dev/null 2>"$tmp/err"; then
  fail "a name that does not exist was reported as a success"
fi
[ -s "$tmp/err" ] || fail "a name that does not exist gave no reason"
echo "ok ($case)"
