#!/bin/bash
# run.sh OUT [BUILD...]: images.py, then facts.py with the boot test's loader as it is on master.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$1; shift
git -C "$here" fetch -q --depth 1 origin master
src=$(mktemp -d); git -C "$here/../.." archive FETCH_HEAD arm64-boot-test/src | tar x -C "$src"; git -C "$here" rev-parse FETCH_HEAD
gcc -O2 -Wall -I"$src/arm64-boot-test/src" -o "$src/places" "$here/places.c" "$src"/arm64-boot-test/src/{loader,dt}.c
[ -f "$here/images.json" ] && cp "$here/images.json" "$out/" || timeout 900 python3 -u "$here/images.py" "$out/images.json"
jq -c --slurpfile r "$here/../recoveries.json" '. as $i | . + [$r[0].recoveries[] | select(.update and (.version | startswith("1") or startswith("26")) and (.version | startswith("10.") | not)) | select(.build as $b | $i | all(.build != $b)) | {version, build, size: 0, url: .update}]' "$out/images.json" > "$out/all.json"
jq length "$out/all.json"
python3 -u "$here/facts.py" "$out/all.json" "$src/places" "$out/facts.jsonl" "$@" || true
