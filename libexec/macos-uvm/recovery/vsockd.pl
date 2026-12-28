#!/usr/bin/perl
# Command service on vsock port 1024: the first line of a connection is a bash
# command, the rest of the stream is its standard input, and its output goes back
# after one acknowledgement byte (0x06).
# Recovery's perl has no Socket module, so the constants are numeric (AF_VSOCK 40).
my $port = $ARGV[0] || 1024;
socket(my $s, 40, 1, 0) or die "vsockd: socket: $!\n";
bind($s, pack("CCSLL", 12, 40, 0, $port, 0xffffffff)) or die "vsockd: bind: $!\n";
listen($s, 16) or die "vsockd: listen: $!\n";
print "UVM-VSOCK listening on port $port\n";
$SIG{CHLD} = 'IGNORE';
while (1) {
  accept(my $c, $s) or next;
  next if fork;
  close $s;
  my ($cmd, $b) = ("", "");
  while (sysread($c, $b, 1) == 1 && $b ne "\n") { $cmd .= $b }
  syswrite($c, "\x06");
  open(STDIN, "<&", $c); open(STDOUT, ">&", $c); open(STDERR, ">&", $c);
  exec "/bin/bash", "-c", $cmd;
  exit 127;
}
