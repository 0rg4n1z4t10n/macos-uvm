#!/bin/bash
# settle.sh [BUSY [MAX]]: in the VM, after the iPhone's start: wait until all processors together were busy for less than BUSY % (35) in
# two times 10 s in a row, at most MAX s (600). iOS draws its widgets after a start, and a UI test's runner that needs over a minute for its own start then is killed.
exec /usr/bin/perl -e '
($most, $max) = @ARGV; ($t0, $last, $calm) = (time, time, 0); chomp($n = `sysctl -n hw.ncpu`);
sub used { my %u; for (`ps axo pid=,time=`) { next unless /(\d+)\s+(\S+)/; my ($p, $s) = ($1, 0); $s = $s * 60 + $_ for split /[:-]/, $2; $u{$p} = $s } %u }
%was = used(); $| = 1;
while (time - $t0 < $max) {
  sleep 10; my %now = used(); my ($d, $s) = (time - $last, 0); $last = time;
  for (keys %now) { my $u = $now{$_} - ($was{$_} || 0); $s += $u if $u > 0 } %was = %now;
  my $busy = 100 * $s / ($d * $n); printf "%d ", $busy; $calm = $busy < $most ? $calm + 1 : 0;
  if ($calm == 2) { printf "%%: calm after %d s\n", time - $t0; exit 0 }
}
print "%: not calm after $max s\n"' "${1:-35}" "${2:-600}"
