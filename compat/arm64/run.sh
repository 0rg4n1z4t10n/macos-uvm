#!/bin/bash
# run.sh OUT [BUILD...]: images.py, then facts.py with the boot test's loader as it is on master.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$1; shift
git -C "$here" fetch -q --depth 1 origin master
src=$(mktemp -d); git -C "$here/../.." archive FETCH_HEAD arm64-boot-test/src | tar x -C "$src"; git -C "$here" rev-parse FETCH_HEAD
gcc -O2 -Wall -I"$src/arm64-boot-test/src" -o "$src/places" "$here/places.c" "$src"/arm64-boot-test/src/{loader,dt}.c
[ -f "$here/images.json" ] && cp "$here/images.json" "$out/" || timeout 900 python3 -u "$here/images.py" "$out/images.json"
python3 -u "$here/facts.py" "$out/images.json" "$src/places" "$out/facts.jsonl" "$@"
