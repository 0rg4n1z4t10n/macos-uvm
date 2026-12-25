#!/usr/bin/perl
# plain-symbols.pl ARCHIVE...: turns the debugger's entries in the symbol tables of static libraries into plain local ones, in place.
# zig's linker stops at some of them ("unhandled symbol stab type"), as in Ruby's own library, which gems link in their tests.
use strict; use warnings;
for my $path (@ARGV) {
  open(my $f, "+<:raw", $path) or die "$path: $!\n";
  my ($data, $changed) = ("", 0);
  { local $/; $data = <$f>; }
  next unless substr($data, 0, 8) eq "!<arch>\n";
  for (my $at = 8; $at + 60 <= length $data;) {
    my ($name, $size) = (substr($data, $at, 16), substr($data, $at + 48, 10) + 0);
    my $o = $at + 60 + ($name =~ m{^#1/(\d+)} ? $1 : 0);
    if (substr($data, $o, 4) eq "\xcf\xfa\xed\xfe") {
      my ($n, $p) = (unpack("V", substr($data, $o + 16, 4)), $o + 32);
      while ($n--) {
        my ($command, $length, $table, $count) = unpack("V4", substr($data, $p, 16));
        if ($command == 2) {
          for (my $e = $o + $table; $count--; $e += 16) {
            next unless ord(substr($data, $e + 4, 1)) & 0xe0;
            substr($data, $e + 4, 12) = pack("CCvx8", 2, 0, 0); $changed++;
          }
        }
        $p += $length;
      }
    }
    $at += 60 + $size; $at++ if $at % 2;
  }
  seek($f, 0, 0); print $f $data; close($f) or die "$path: $!\n";
  print "$path: $changed entries\n";
}
