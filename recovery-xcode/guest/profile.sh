#!/bin/bash
# profile.sh PID: in the VM, every 15 s while PID lives: how busy the 4 processors were, what used them, page faults and reads, and iOS's own phase.
exec /usr/bin/perl -e '
$pid = shift; $t0 = time; ($last, %was) = (time);
sub secs { my $s = 0; $s = $s * 60 + $_ for split /[:-]/, shift; $s }
sub vm { my %v; for (`vm_stat`) { $v{$1} = $2 if /^"?([A-Za-z -]+)"?:\s+(\d+)/ } %v }
%v0 = vm(); print "  time  busy ready disk   faults   zeroed  read-MB  most time since the last line | phase\n";
for (`ps axo pid=,time=`) { $was{$1} = secs($2) if /(\d+)\s+(\S+)/ }
while (kill 0, $pid) {
  sleep 15; my (%now, %name, $r, $u); $u = 0;
  for (`ps axo pid=,stat=,time=,command=`) { next unless /^\s*(\d+)\s+(\S+)\s+(\S+)\s+(.*)/; my ($p, $s, $c, $n) = ($1, $2, $3, $4); $r++ if $s =~ /^R/; $u++ if $s =~ /^U/; $now{$p} = secs($c); $n =~ s/ (?:-|LAUNCHED|daemon).*//; $n =~ s|.*/||; $name{$p} = substr $n, 0, 22 }
  my $d = time - $last; $last = time; my %u; $u{$_} = $now{$_} - ($was{$_} || 0) for keys %now; %was = %now;
  my $sum = 0; $sum += $_ > 0 ? $_ : 0 for values %u; my @top = (sort { $u{$b} <=> $u{$a} } keys %u)[0 .. 3];
  my %v = vm(); my $ph = `grep -vE "^\\s*\$|===|Elapsed" /tmp/bs.txt | tail -1`; $ph =~ s/^\s+|\s+$//g;
  printf "%5d s %4d%% %5d %4d %8d %8d %8d  %s | %s\n", time - $t0, 100 * $sum / ($d * 4), $r, $u, map({ $v{$_} - $v0{$_} } "Translation faults", "Pages zero filled"), ($v{"Pageins"} - $v0{"Pageins"}) * 4 / 1024, join(", ", map { sprintf "%s %.0f", $name{$_}, $u{$_} } @top), substr $ph, 0, 60;
  %v0 = %v;
}' "$1"
