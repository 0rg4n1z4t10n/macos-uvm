#!/bin/bash
# The Apple silicon guest takes writable.c and block_cow from the commit that arm64-boot-test/guest/get.sh pins: they must be this tree's.
set -euo pipefail
cd "$(dirname "$0")/.."
w=$(sed -n 's/^w=\([0-9a-f]\{40\}\)$/\1/p' arm64-boot-test/guest/get.sh)
[ -n "$w" ] || { echo "check-guest-pin: no pinned commit (w=) in arm64-boot-test/guest/get.sh"; exit 1; }
git cat-file -e "$w^{commit}" 2> /dev/null || git fetch -q --depth 1 origin "$w"
bad=0
for f in vmm/guest/writable.c vmm/hv/src/lib/block_cow.c vmm/hv/src/include/xhyve/block_cow.h; do
  if ! git show "$w:$f" | cmp -s - "$f"; then
    echo "check-guest-pin: $f differs from the one the Apple silicon guest takes (arm64-boot-test/guest/get.sh, w=${w:0:12}): move w= to a commit with this tree's $f"
    bad=1
  fi
done
[ $bad = 0 ] && echo "check-guest-pin: the Apple silicon guest's writable.c and block_cow are this tree's"
exit $bad
