#!/bin/bash
# fetch.sh DIR: Apple's command line tools for macOS 10.15 as its software update offers them (product 001-89745 of 27 April 2021), into DIR: the programs
# (355 MB) and the SDK of macOS 11 (53 MB). The hashes are those in Apple's list on swscan.apple.com, read on 28 December 2026: of a package's own list of
# its files, which has the hash of each.
set -euo pipefail
from=https://swcdn.apple.com/content/downloads/46/21/001-89745-A_56FM390IW5/v1um2qppgfdnam2e9cdqcqu2r6k8aa3lis
cd "$1"
while read -r hash name; do
  [ -s "$name" ] || { curl -fsS --retry 3 --connect-timeout 20 -o "$name.part" "$from/$name" && mv "$name.part" "$name"; }
  perl -MDigest::SHA=sha1_hex -MCompress::Zlib -e 'my ($file, $want) = @ARGV; open my $f, "<:raw", $file or die; read $f, my $head, 28;
    my ($magic, $skip, undef, $packed) = unpack "a4 n n Q>", $head; $magic eq "xar!" or die "not a package\n";
    seek $f, $skip, 0; read $f, my $list, $packed; sha1_hex($list) eq $want or die "not the one in the list of Apple\n";
    my ($data) = uncompress($list) =~ m{<data>((?:(?!</?data>).)*)</data>(?:(?!</?file).)*<name>Payload</name>}s or uncompress($list) =~ m{<name>Payload</name>(?:(?!</?file).)*?<data>(.*?)</data>}s or die "no Payload\n";
    my ($at) = $data =~ m{<offset>(\d+)<}; my ($size) = $data =~ m{<length>(\d+)<}; my ($sum) = $data =~ m{<archived-checksum style="sha1">([0-9a-f]{40})<} or die "no hash\n";
    seek $f, $skip + $packed + $at, 0; my $sha = Digest::SHA->new(1);
    while ($size > 0) { my $n = read($f, my $part, $size < 1 << 20 ? $size : 1 << 20) or die "too short\n"; $sha->add($part); $size -= $n }
    $sha->hexdigest eq $sum or die "damaged\n"' "$name" "$hash" || { rm -f "$name"; echo "fetch.sh: $name" >&2; exit 1; }
done <<'END'
6fc4bf68c7ddad14045fd034774f980ab06275f9 CLTools_Executables.pkg
4bad942231bc081c3050526aaf95dbeeae335a7e CLTools_macOSNMOS_SDK.pkg
END
