#!/usr/bin/perl
# grow.pl DISK MB: makes the disk image MB larger, with its partition and the HFS+ volume in it. The volume isn't mounted by anybody, and wasn't left open.
# HFS+ as Apple's note TN1150 describes it: more blocks in the header, their bits in the allocation file, the header's copy at the new end.
use strict;
use warnings;

my ($file, $mb) = @ARGV;
open my $disk, '+<:raw', $file or die "$file: $!\n";
my $old = -s $disk;
my $size = $old + $mb * 1048576;

sub get { my ($at, $n) = @_; my $s; seek $disk, $at, 0; (read($disk, $s, $n) // 0) == $n or die "grow: the disk ends at $at\n"; $s }
sub put { my ($at, $s) = @_; seek $disk, $at, 0; print $disk $s or die "grow: $!\n" }
sub crc { my $c = 0xffffffff; for my $b (unpack 'C*', shift) { $c ^= $b; $c = $c & 1 ? $c >> 1 ^ 0xedb88320 : $c >> 1 for 1 .. 8 } $c ^ 0xffffffff }
sub volume { get($_[0] + 1024, 2) =~ /^H[+X]/ }

# Where the volume begins, how long it may be, and what is to be written once it fits.
my ($start, $end, $table) = (0, $size, sub { });
if (get(512, 8) eq 'EFI PART') {
  my $header = get(512, 512);
  my ($entries, $count, $each) = unpack 'x72 Q< V V', $header;
  my $all = get($entries * 512, $count * $each);
  my ($i) = grep { my $first = unpack 'x32 Q<', substr $all, $_ * $each; $first && volume($first * 512) } 0 .. $count - 1;
  my $last = $size / 512 - 34;
  $start = 512 * unpack 'x32 Q<', substr $all, $i * $each;
  $end = ($last + 1) * 512;
  grep { $_ != $i && 512 * unpack('x32 Q<', substr $all, $_ * $each) > $start } 0 .. $count - 1 and die "grow: a partition lies behind the volume's\n";
  $table = sub {
    substr($all, $i * $each + 40, 8) = pack 'Q<', $_[0] / 512 - 1;
    for ([1, $size / 512 - 1, $entries], [$size / 512 - 1, 1, $size / 512 - 33]) {
      my ($here, $other, $at) = @$_;
      my $h = $header;
      substr($h, 24, 16) = pack 'Q< Q<', $here, $other;
      substr($h, 48, 8) = pack 'Q<', $last;
      substr($h, 72, 8) = pack 'Q<', $at;
      substr($h, 88, 4) = pack 'V', crc($all);
      substr($h, 16, 4) = pack 'V', 0;
      substr($h, 16, 4) = pack 'V', crc(substr $h, 0, unpack 'x12 V', $h);
      put($at * 512, $all);
      put($here * 512, $h);
    }
  };
} elsif (!volume(0)) {
  my $block = get(0, 2) eq 'ER' ? unpack 'x2 n', get(0, 4) : 512;
  my $count = unpack 'x4 N', get($block, 8);
  my @parts = map { [$_, unpack 'x8 N N x32 A32', get($_ * $block, 512)] } 1 .. $count;
  my ($p) = grep { $_->[3] =~ /HFS/ && volume($_->[1] * $block) } @parts or die "grow: no HFS+ volume found\n";
  my @behind = grep { $_->[1] > $p->[1] } @parts;
  grep { $_->[3] ne 'Apple_Free' } @behind and die "grow: a partition lies behind the volume's\n";
  $start = $p->[1] * $block;
  $table = sub {
    my $blocks = ($_[0] - $start) / $block;
    put($p->[0] * $block + 12, pack 'N', $blocks);
    put($p->[0] * $block + 84, pack 'N', $blocks);
    put($_->[0] * $block + 8, pack 'N N', $_[0] / $block, ($size - $_[0]) / $block) for @behind;
    put(4, pack 'N', $size / $block) if get(0, 2) eq 'ER';
  };
}

my $h = get($start + 1024, 512);
my ($flags, $unit, $total, $free) = unpack 'x4 N x32 N N N', $h;
$flags & 0x100 or die "grow: the volume wasn't closed\n";
my $blocks = int(($end - $start) / $unit);
$blocks > $total or die "grow: no room\n";
$end = $start + $blocks * $unit;
truncate $disk, $size or die "grow: $!\n";

# The bits: what the allocation file has, the old copy of the header freed, and a new piece of that file at the volume's old end if it's too short.
my ($length, $clump, $held, @extents) = unpack 'x112 Q> N N N16', $h;
my $bits = '';
my @pieces = @extents;
while (my ($at, $n) = splice @pieces, 0, 2) { $bits .= get($start + $at * $unit, $n * $unit) if $n }
length($bits) == $held * $unit or die "grow: the allocation file is in too many pieces\n";
my $bit = sub { my ($n, $on) = @_; vec($bits, $n ^ 7, 1) = $on };
my $tail = int((1024 + $unit - 1) / $unit);
$bit->($_, 0) for $total - $tail .. $total - 1;
my $more = int(($blocks / 8 + $unit - 1) / $unit) - $held;
$more = 0 if $more < 0;
if ($more) {
  my ($i) = grep { !$extents[2 * $_ + 1] } 0 .. 7;
  defined $i or die "grow: the allocation file is in too many pieces\n";
  @extents[2 * $i, 2 * $i + 1] = ($total, $more);
  $bits .= "\0" x ($more * $unit);
  $held += $more;
  $length = $held * $unit;
  $bit->($_, 1) for $total .. $total + $more - 1;
}
$bit->($_, 1) for $blocks - $tail .. $blocks - 1;
substr($h, 112, 80) = pack 'Q> N N N16', $length, $clump, $held, @extents;
substr($h, 44, 8) = pack 'N N', $blocks, $free + $blocks - $total - $more;
@pieces = @extents;
my $from = 0;
while (my ($at, $n) = splice @pieces, 0, 2) { put($start + $at * $unit, substr $bits, $from, $n * $unit) if $n; $from += $n * $unit }
$table->($end);
put($start + 1024, $h);
put($end - 1024, $h);
close $disk or die "grow: $!\n";
printf "grow: %d MB free of %d\n", ($free + $blocks - $total - $more) * $unit / 1048576, $blocks * $unit / 1048576;
