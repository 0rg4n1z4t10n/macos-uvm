#!/bin/bash
# toggles.sh REF WORK BUILD...: builds the VMM's loader and hostfs of commit REF (with our patches if it is compat/uvm-ref) as Linux programs and runs toggles-check.py with them.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd); ref=$1 work=$2; shift 2
mkdir -p "$work"
git -C "$here/../.." fetch -q --no-tags --depth 1 origin "$ref"
git -C "$here/../.." worktree add -q --detach "$work/vmm" FETCH_HEAD
[ "$ref" != "$(cat "$here/../uvm-ref")" ] || (cd "$work/vmm" && git apply "$here"/../uvm-patches/*.patch "$here"/../toggles/patch/*.patch)
hv=$work/vmm/vmm/hv
cc -std=gnu11 -w -O1 -D_GNU_SOURCE -include "$hv/linux/include/compat.h" -I"$hv/linux/include" -isystem "$hv/src/include" "$hv/tests/kcload.c" "$hv"/src/lib/firmware/kc*.c -lpthread -o "$work/kcload"
cc -std=gnu11 -w -O2 -o "$work/hostfs" "$work"/vmm/vmm/hostbase/{hostfs,hfsclean}.c -lpthread
python3 -u "$here/toggles-check.py" "$work" "$@"
