#!/bin/bash
# build-check.sh [OUT]: the boot test at the commit in ref with our patches: its tests, then the whole app, on Linux.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) out=$(cd "${1:-/tmp}" && pwd) tree=$(mktemp -d)/tree
git -C "$here" fetch -q --depth 1 origin "$(cat "$here/ref")"
git -C "$here" worktree add -q --detach "$tree" FETCH_HEAD
git -C "$tree" -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com am -q "$here"/patch/*.patch
python3 -m pip install -q --user --break-system-packages ziglang==0.15.2
cd "$tree/arm64-boot-test"
clang -g -fsanitize=address,undefined -Wall -Wextra -Werror -o /tmp/test_loader test/test_loader.c src/loader.c src/dt.c
ASAN_OPTIONS=detect_leaks=0 /tmp/test_loader
clang -g -fsanitize=address,undefined -Wall -Wextra -Wno-unused-parameter -I../vmm/hv/src/include "-DLIST_CODE=\"$(src/list-code.sh)\"" -o /tmp/test_shorten test/test_shorten.c src/{shorten,loader,dt}.c ../vmm/hv/src/lib/firmware/kctrim.c -lcrypto
ASAN_OPTIONS=detect_leaks=0 /tmp/test_shorten
for v in plain asan tsan; do pci/test/run.sh $v & p+=($!); done; for i in "${p[@]}"; do wait "$i"; done
VERSION=0.0.0 ./build.sh 2>&1 | tail -30
ls -l build/*.dmg; python3 "$here/links.py" imports "build/dmg/macOS Boot Test.app/Contents/Helpers" > "$out/imports.json"
