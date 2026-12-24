#!/bin/bash
# Does our loader put a version's own kernel into memory as it should, and which of our changes to the loaded
# copy find their place in it? loader-check.sh VERSION
# Runs nothing of Apple's: the loader is a Linux program here, and what it loaded is only compared with the file.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); v=$1; repo=$here/../..; failed=0
# The kernel branch has all changes, the VMM's branch those in use; the loader's patches go on top of both.
git -C "$repo" fetch -q --no-tags --depth 1 origin claude/project-thread-zzi2w0:refs/loader/vmm claude/own-kernel-e8u16e:refs/loader/kernel || exit 1
src=$(mktemp -d)
for b in vmm kernel; do
  git -C "$repo" worktree add -q --detach "$src/$b" refs/loader/$b || exit 1
  git -C "$src/$b" apply --index "$here"/../vmm-patches/000[346]-*.patch || exit 1
  echo "loader $b: $(git -C "$repo" rev-parse --short refs/loader/$b) with our patches"
  hv=$src/$b/vmm/hv
  cc -std=gnu11 -w -g -D_GNU_SOURCE -fsanitize=address,undefined -fno-sanitize=alignment -include "$hv/linux/include/compat.h" -I"$hv/linux/include" \
    -isystem "$hv/src/include" "$hv/tests/kcload.c" "$hv"/src/lib/firmware/kc{boot,trim,prep}.c -lpthread -o "$src/kcload-$b" || exit 1
done
python3 "$src/vmm/vmm/hv/tests/test_kcboot.py" | tail -1 || exit 1

. "$here/unpack-recovery.sh"
kernel=$(python3 -I "$here/find-kernel.py" "$root") || exit 1
echo "kernel file: ${kernel#"$root"}, $(stat -c %s "$kernel") bytes"
python3 -I "$src/vmm/vmm/tools/unpack-kernel.py" "$kernel" "$d/kernel" || exit 1
strings -n 20 "$d/kernel" | grep -m1 "Darwin Kernel Version" | sed 's/^/KERNEL /'

export ASAN_OPTIONS=detect_leaks=0
arguments="serial=0 keepsyms=1"
load() { # load LOADER [NAME=VALUE]...
  local b=$1; shift
  env "$@" "$src/kcload-$b" "$d/kernel" media=11111111-2222-3333-4444-555555555555 "$arguments" "$d/memory" > "$d/registers" 2> "$d/said"
}
check() { python3 -I "$src/vmm/vmm/hv/tests/kcload_check.py" "$d/kernel" "$d/memory" "$d/registers" "$@"; }
for b in vmm kernel; do
  echo "== $b: as in the file"; load $b && check || failed=1; cat "$d/said"
  echo "== $b: without the zeroing"; load $b UVM_VMM_FRESH_MEMORY=1 && check 5 | grep -E "bytes changed|result" || failed=1; grep zeroing "$d/said"
done
one() { # one WHAT NAME=VALUE...: what a change says on this kernel
  local what=$1; shift
  load kernel "$@"; local code=$?
  echo "CHANGE $what: $(grep -vE "kernel collection at|^$" "$d/said" | sed 's/kcboot: //' | paste -sd'|' - | cut -c1-300)$([ $code = 0 ] || echo " EXIT $code")"
}
classes='IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*'
one "zeroing left out" UVM_VMM_FRESH_MEMORY=1
one "16 MB page chunks" UVM_VMM_PAGE_CHUNK=1
python3 -I "$here/chunk-places.py" "$d/kernel"
one "pages later" UVM_VMM_PAGES_LATER=5000
one "pages later, own thread" UVM_VMM_PAGES_LATER=5000 UVM_VMM_PAGES_PRIORITY=20
one "no wait between processors" UVM_VMM_FAST_IPI=1
one "lazy timer" UVM_VMM_LAZY_TIMER=1
one "variables" UVM_VMM_SET=vm_object_copy_delayed_paging_wait_disable=1,vm_page_bucket_count=131072,preheat_min_bytes=32768:262144
one "shorter driver list" UVM_VMM_TRIM=1 "UVM_VMM_DROP_CLASSES=$classes"
python3 -I "$here/prelink-list.py" "$d/kernel" "$d/memory" || failed=1
arguments=serial=0 one "symbols left out" UVM_VMM_LINKEDIT=0
one "drivers left out" UVM_VMM_TRIM=1 "UVM_VMM_KEXTS=$src/kernel/vmm/kernel/sets/loaded.txt"
python3 -I "$here/netkey-room.py" "$d/kernel" 2> /dev/null
echo "CHANGE network card names: $(python3 -I "$src/vmm/vmm/guest/netkey.py" "$d/kernel" com.apple.security.uvm-names-network-interfaces 2>&1 | tail -1 | sed "s|$d/||")"
[ $failed = 0 ] && echo "loader $v: good" || echo "loader $v: WRONG"
exit $failed
