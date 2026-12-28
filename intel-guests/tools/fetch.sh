#!/bin/bash
# fetch.sh DIR: Apple's command line tools for macOS 10.15 as its software update offers them (product 001-89745 of 27 April 2021), into DIR: the programs
# (355 MB) and the SDK of macOS 11 (53 MB). The hashes are those in Apple's list on swscan.apple.com, read on 28 December 2026.
set -euo pipefail
from=https://swcdn.apple.com/content/downloads/46/21/001-89745-A_56FM390IW5/v1um2qppgfdnam2e9cdqcqu2r6k8aa3lis
cd "$1"
while read -r hash name; do
  [ -s "$name" ] || { curl -fsS --retry 3 --connect-timeout 20 -o "$name.part" "$from/$name" && mv "$name.part" "$name"; }
  perl -MDigest::SHA -e 'exit(Digest::SHA->new(1)->addfile($ARGV[0], "b")->hexdigest ne $ARGV[1])' "$name" "$hash" || { rm -f "$name"; echo "fetch.sh: $name is not the one in Apple's list" >&2; exit 1; }
done <<'END'
6fc4bf68c7ddad14045fd034774f980ab06275f9 CLTools_Executables.pkg
4bad942231bc081c3050526aaf95dbeeae335a7e CLTools_macOSNMOS_SDK.pkg
END
