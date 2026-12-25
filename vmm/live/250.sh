#now
# A shorter watch.pl for the rounds of 248 still to come: how long programs take that start across the switch.
cat > watch.new <<'X'
$| = 1; sub now { my $b = pack("q2", 0, 0); syscall(116, $b, 0); my ($s, $u) = unpack("ql", $b); $s + $u / 1e6 } sub nap { select(undef, undef, undef, 0.02) }
my $t = now(); my $n = 0; printf "asked at %.3f\n", $t; kill "USR1", 1;
while (now() - $t < 12) { $n++; my $s = now(); system("/usr/bin/true"); my $e = now(); printf "  a program from %.2f to %.2f s\n", $s - $t, $e - $t if $e - $s > 0.15; nap() }
print "$n programs\n"
X
mv watch.new watch.pl
