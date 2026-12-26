#!/bin/bash
# Tests the VMM's changes to a loaded collection (vmm/hv/src/lib/firmware/kcprep.c, kctrim.c) without a VM:
# test.sh HV_DIR XNU_SOURCE KERNEL [ROUNDS]. KERNEL is our own build; XNU's code is the other side of both comparisons.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
hv=$1 xnu=$2 kernel=$3 rounds=${4:-2000}
out=$(mktemp -d)
trap 'rm -r "$out"' EXIT
export ASAN_OPTIONS=detect_leaks=0

CC=gcc "$here/kcprep_check.sh" "$xnu" "$hv" "$out/prep"
for pages in 0 200; do
	"$here/../boot/mkcollection.py" "$kernel" "$out/kc" "$pages"
	"$out/prep" "$out/kc"
done

parser=$xnu/libkern/libkern/c++/OSUnserializeXMLSharedImplementation.h trim=$hv/src/lib/firmware/kctrim.c
inc=("-I$hv/src/include" "-I$hv/src/include/xhyve/firmware" "-I$here/oracle")
san="-g -O1 -fsanitize=address,undefined -fno-sanitize-recover"
gcc -std=c11 -Wall -Wextra -Wshadow $san "${inc[@]}" "$trim" "$here/kctrim_test.c" -o "$out/test"
"$out/test" "$rounds"
gcc -std=c11 $san "${inc[@]}" -c "$trim" -o "$out/kctrim.o"
g++ -std=gnu++17 -w -g -O1 -fsanitize=address "${inc[@]}" -DXNU_PARSER="\"$parser\"" -c "$here/oracle/parser.cpp" -o "$out/parser.o"
g++ -std=gnu++17 -w $san "${inc[@]}" "$here/oracle/diff_fuzz.cpp" "$out/parser.o" "$out/kctrim.o" -o "$out/diff"
for i in 1 2 3; do
	"$here/gen.py" "$out/a$i" 6 5 2 all $i
	"$here/gen.py" "$out/u$i" 8 6 1 used $i
done
"$here/gen.py" "$out/n" 6 5 1 none 4
"$out/diff" $((rounds * 10)) 1 "$out"/[aun][123] "$out/n"
gcc -std=c11 -O2 "${inc[@]}" -c "$trim" -o "$out/fast.o"
g++ -std=gnu++17 -w -O2 "${inc[@]}" -DXNU_PARSER="\"$parser\"" "$here/oracle/parser.cpp" "$here/oracle/bench.cpp" "$out/fast.o" -o "$out/bench"
"$here/gen.py" "$out/big" 239 5000 7 all
"$out/bench" "$out/big" strip keys quiet drop
