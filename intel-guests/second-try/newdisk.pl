# newdisk.pl IMAGE SECTORS: an empty disk with one HFS+ partition by GUID, "UVM-BLANK" in its first bytes. Apple's installer of 10.8 takes no other partition table
use strict; use Compress::Zlib 'crc32';
my ($path, $n) = @ARGV; $n ||= 41943040;
my $guid = sub { my ($a, $b, $c, $d) = $_[0] =~ /^(.{8})-(.{4})-(.{4})-(.*)$/; $d =~ tr/-//d; pack 'V v v H16', hex $a, hex $b, hex $c, $d };
my $random = sub { open my $f, '<:raw', '/dev/urandom'; read $f, my $r, 16; substr($r, 7, 1) = chr(ord(substr $r, 7, 1) & 15 | 64); substr($r, 8, 1) = chr(ord(substr $r, 8, 1) & 63 | 128); $r };
my $entries = $guid->('48465300-0000-11AA-AA11-00306543ECAC') . $random->() . pack 'Q< Q< Q< a72', 2048, $n - 2049, 0, join '', map { "$_\0" } split //, 'Macintosh HD';
$entries .= "\0" x (16384 - length $entries);
my $disk = $random->();
my $head = sub { my ($here, $there, $at) = @_; my $make = sub { pack 'a8 V V V V Q< Q< Q< Q< a16 Q< V V V', 'EFI PART', 0x10000, 92, $_[0], 0, $here, $there, 34, $n - 34, $disk, $at, 128, 128, crc32($entries) }; my $h = $make->(crc32($make->(0))); $h . "\0" x (512 - length $h) };
open my $f, '+>:raw', $path or die "$path: $!"; truncate $f, $n * 512;
print $f pack 'a446 C8 V2 x48 v', 'UVM-BLANK', 0, 0, 2, 0, 0xee, 255, 255, 255, 1, $n - 1, 0xaa55;
print $f $head->(1, $n - 1, 2), $entries; seek $f, ($n - 33) * 512, 0; print $f $entries, $head->($n - 1, 1, $n - 33); close $f or die $!;
