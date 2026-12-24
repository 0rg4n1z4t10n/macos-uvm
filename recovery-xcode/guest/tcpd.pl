#!/usr/bin/perl
# In the VM: serve commands on TCP port 7000 of the host-only network, several
# at once. Request: "LENGTH\n", a bash script of LENGTH bytes, then its stdin
# until EOF. Answer: the output, then "\nrc=N\n". Client: tools/gsh.py.
use strict; use Socket;
$SIG{CHLD} = 'IGNORE';
socket(my $s, PF_INET, SOCK_STREAM, 6) or die $!;
setsockopt($s, SOL_SOCKET, SO_REUSEADDR, 1);
bind($s, sockaddr_in(7000, INADDR_ANY)) or die $!; listen($s, 20) or die $!;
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
