# tree.pl FILE [MIN] [UNTIL]: tree of what uvm-stand saw, inclusive ms, waiting part, first and last time
my ($f, $min, $until) = @ARGV; $min ||= 25; $until ||= 1e9; open F, $f; my (@t, %n); my $prev = 0;
while (<F>) { chomp; my ($h, @s) = split /\|/; my ($ms, $r) = split / /, $h; next if $ms !~ /^\d+$/ || $ms > $until; my $d = $ms - $prev; $prev = $ms; $d = 1 if $d < 0; my $k = ""; splice @s, 1, 1 if @s > 1; for my $x (reverse @s) { $x =~ s/\s+$//; $k .= "|$x"; my $o = $n{$k} ||= [0, 0, $ms, $ms, 0]; $o->[0] += $d; $o->[1] += $d if $r eq 'w'; $o->[3] = $ms } }
my %c; for (keys %n) { my $p = $_; $p =~ s/\|[^|]*$//; push @{$c{$p}}, $_ }
sub show { my ($k, $ind) = @_; for my $q (sort { $n{$a}[2] <=> $n{$b}[2] } @{$c{$k} || []}) { my $o = $n{$q}; next if $o->[0] < $min; my @u = grep { $n{$_}[0] >= $min } @{$c{$q} || []}; my $x = $q; $x =~ s/.*\|//; my $same = @u == 1 && $n{$u[0]}[0] > $o->[0] * 0.93; printf "%s%d ms (w %d) %d-%d %s\n", " " x $ind, $o->[0], $o->[1], $o->[2], $o->[3], substr $x, 0, 110 unless $same; show($q, $same ? $ind : $ind + 1) } }
show("", 0);
