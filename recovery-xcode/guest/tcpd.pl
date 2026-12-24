#!/usr/bin/perl
# In the VM: serve commands on TCP port 7000 of the host-only network, several
# at once. Request: "LENGTH\n", a bash script of LENGTH bytes, then its stdin
# until EOF (Recovery's perl has no Socket module, hence the numbers). Answer: the output, then "\nrc=N\n". Client: tools/gsh.py.
use strict;
$SIG{CHLD} = 'IGNORE';
socket(my $s, 2, 1, 6) or die $!;
setsockopt($s, 0xffff, 4, 1);
bind($s, pack("CCnx12", 16, 2, 7000)) or die $!; listen($s, 20) or die $!;
while (1) {
  accept(my $c, $s) or next;
  if (fork) { close $c; next }
  $SIG{CHLD} = 'DEFAULT'; close $s;
  my ($n, $x) = ('', '');
  while (sysread($c, $x, 1) && $x ne "\n") { $n .= $x }
  my $cmd = '';
  while (length($cmd) < $n) { sysread($c, $x, $n - length($cmd)) or last; $cmd .= $x }
  my $pid = fork;
  if (!$pid) {
    open(STDIN, '<&', $c); open(STDOUT, '>&', $c); open(STDERR, '>&', $c);
    $ENV{HOME} = '/var/root'; $ENV{TMPDIR} = '/uvm/tmp/'; setpgrp(0, 0);
    exec '/bin/bash', '-c', $cmd;
  }
  waitpid($pid, 0); syswrite($c, "\nrc=" . ($? >> 8) . "\n"); exit 0;
}
