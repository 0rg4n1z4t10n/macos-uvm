#!/bin/bash
# run.sh OUT [BUILD...]: facts.py for the restore images in images.json, then for Apple's whole updates (recoveries.json) of builds that have none,
# with the boot test's loader at the commit in ref and our patches on it.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "$1" && pwd); shift
src=$(mktemp -d)
git -C "$here" fetch -q --depth 1 origin "$(cat "$here/ref")"
git -C "$here/../.." archive FETCH_HEAD arm64-boot-test vmm/hv | tar x -C "$src"
cat "$here"/patch/*.patch | patch -s -p1 -d "$src"
gcc -O2 -Wall -I"$src/arm64-boot-test/src" -I"$src/vmm/hv/src/include" "-DLIST_CODE=\"$("$src/arm64-boot-test/src/list-code.sh")\"" -o "$src/places" "$here/places.c" "$src"/arm64-boot-test/src/{loader,dt,shorten}.c "$src/vmm/hv/src/lib/firmware/kctrim.c" -lcrypto
jq --slurpfile r "$here/../recoveries.json" '. as $i | . + [$r[0].recoveries[] | select(.update and (.version | startswith("10.") | not)) | select(.build as $b | $i | all(.build != $b)) | {version, build, size: 0, url: .update}]' "$here/images.json" > "$out/all.json"
jq length "$out/all.json"
python3 -u "$here/facts.py" "$out/all.json" "$src/places" "$out/facts.jsonl" "$@" || true
