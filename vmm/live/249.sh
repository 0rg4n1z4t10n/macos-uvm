#now
# watch.pl for the rounds of 248 still to come: recovery's perl has no Time::HiRes.
cat > watch.new <<'X'
$| = 1; sub now { my $b = pack("q2", 0, 0); syscall(116, $b, 0); my ($s, $u) = unpack("ql", $b); $s + $u / 1e6 } sub nap { select(undef, undef, undef, 0.02) }
my $t = now(); my ($n, $first) = (0, 0); printf "asked at %.3f\n", $t; kill "USR1", 1;
while (now() - $t < 60) { $n++; my $s = now(); my $st = system("/bin/launchctl list > /dev/null 2>&1"); $first = now() - $s if $n == 1; last if $st == 0; nap() }
printf "LAUNCHCTL %.2f s after the ask, try %d, the first took %.2f s\n", now() - $t, $n, $first;
for (1, 2) { my $s = now(); system("/private/var/tmp/libs-test /System/Library/Frameworks/WebKit.framework/WebKit"); printf "WEBKIT %.2f s\n", now() - $s }
X
mv watch.new watch.pl
