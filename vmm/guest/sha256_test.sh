#!/bin/bash
# sha256_test.sh: uvm-init's sha256 against sha256sum on lengths around the padding's edges and a few large files.
set -eu
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"${CC:-cc}" -O2 -Wall -Wextra -Dsha256_main=main -o "$work/sha256" "$here/sha256.c"
fail=0
for n in 0 1 3 55 56 57 63 64 65 119 120 127 128 129 65535 65536 65537 1000000 3000001; do
	head -c "$n" /dev/urandom > "$work/f"
	[ "$("$work/sha256" "$work/f" | cut -c1-64)" = "$(sha256sum "$work/f" | cut -c1-64)" ] || { echo "FAIL: $n bytes"; fail=1; }
done
[ "$(printf abc | "$work/sha256" - | cut -c1-64)" = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad ] || { echo "FAIL: abc from stdin"; fail=1; }
! "$work/sha256" "$work/missing" 2> /dev/null || { echo "FAIL: a missing file succeeds"; fail=1; }
[ $fail = 0 ] && echo "PASS: sha256 matches sha256sum"
exit $fail
