#!/bin/bash
# What "system" (hostfs.c) is on this Mac, for all of its macOS and for each folder of it, to compare with another Mac on the same build. Starts no VM.
set -u
here=$(cd "$(dirname "$0")/.." && pwd) t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
make -s -C "$here" || exit 1
sw_vers; uname -mv; diskutil info / | grep -i seal; ls /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld /System/Library/dyld 2> /dev/null
hash() { "$here/build/hostfs" map "$1" "$t/map" | sed 's/.*"files": \([0-9]*\), "folders": \([0-9]*\), "links": \([0-9]*\).*"system": "\([0-9a-f]*\)".*/\4 \1 \2 \3/'; }
mkdir "$t/guest"; : > "$t/guest/uvm-pid1"
for what in full small; do
  GUEST=$t/guest WORK=$t/work "$here/base-spec.sh" "$what" > "$t/spec" || echo "no spec for $what"
  sed '/^system$/q' "$t/spec" > "$t/short"; echo "ALL $what $(hash "$t/short")"
done
grep '^skip' "$t/spec" > "$t/skips"
GUEST=$t/guest WORK=$t/work "$here/base-spec.sh" full | grep '^skip' > "$t/skips"
for d in /bin /sbin /usr/* /System/* /System/Library/* /System/Volumes/Preboot/Cryptexes/{OS,App}/System/{,Library/}*; do
  case $d in /System/Library | /System/Volumes | */Cryptexes/*/System/Library) continue ;; esac
  [ -d "$d" ] && [ ! -L "$d" ] && ! grep -qx "skip	$d" "$t/skips" || continue
  { printf 'volume\tuvm\n'; cat "$t/skips"; printf 'tree\t%s\t/x\nsystem\n' "$d"; } > "$t/short"
  echo "DIR $d $(hash "$t/short")"
done
