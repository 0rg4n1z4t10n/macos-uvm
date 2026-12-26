#!/bin/bash
# Run by .github/workflows/arm-kernel.yml when this file changes. short-list.patch belongs on arm64-boot-test/ of the commit below.
set -euo pipefail
cd "$(dirname "$0")"
base=29d3fc08504bcf02d53fb07623e74c548bd77be3
git fetch -q --depth 1 origin $base
t=$(mktemp -d); git -C "$(git rev-parse --show-toplevel)" archive $base arm64-boot-test vmm | tar x -C "$t"
patch -s -p1 -d "$t" < short-list.patch
build() { (cd "$t/arm64-boot-test" && clang "$@" -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -I../vmm/hv/src/include "-DLIST_CODE=\"$(src/list-code.sh)\"" test/test_shorten.c src/{shorten,loader,dt}.c ../vmm/hv/src/lib/firmware/kctrim.c -lcrypto); }
build -g -fsanitize=address,undefined -o "$t/asan"; ASAN_OPTIONS=detect_leaks=0 "$t/asan"
build -O2 -o "$t/check"; "$t/check"
(cd "$t/arm64-boot-test" && ./build.sh tool && file build/uvm-boot-test) | tail -3
ASAN_OPTIONS=detect_leaks=0 python3 versions.py "$t/asan" 26C91
python3 versions.py "$t/check" "$@"  # with builds after it, only those
