#!/bin/bash
# Does our loader put a version's own kernel into memory as it should, and which of our changes to the loaded
# copy find their place in it? loader-check.sh VERSION
# Runs nothing of Apple's: the loader is a Linux program here, and what it loaded is only compared with the file.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); v=$1; repo=$here/../..; failed=0
# compat/vmm-ref is the VMM's commit that the patches are made for.
git -C "$repo" fetch -q --no-tags --depth 1 origin "$(cat "$here/../vmm-ref")" || exit 1
src=$(mktemp -d)
git -C "$repo" worktree add -q --detach "$src/vmm" FETCH_HEAD || exit 1
git -C "$src/vmm" apply --index "$here"/../vmm-patches/{0001,0009,00[1-9][0-9]}-*.patch || exit 1
echo "loader: $(cat "$here/../vmm-ref") with our patches"
hv=$src/vmm/vmm/hv
cc -std=gnu11 -w -g -D_GNU_SOURCE -fsanitize=address,undefined -fno-sanitize=alignment -include "$hv/linux/include/compat.h" -I"$hv/linux/include" \
  -isystem "$hv/src/include" "$hv/tests/kcload.c" "$hv"/src/lib/firmware/kc*.c -lpthread -o "$src/kcload" || exit 1
python3 "$src/vmm/vmm/hv/tests/test_kcboot.py" | tail -1 || exit 1

. "$here/unpack-recovery.sh"
kernel=$(python3 -I "$here/find-kernel.py" "$root") || exit 1
echo "kernel file: ${kernel#"$root"}, $(stat -c %s "$kernel") bytes"
python3 -I "$src/vmm/vmm/tools/unpack-kernel.py" "$kernel" "$d/kernel" || exit 1
strings -n 20 "$d/kernel" | grep -m1 "Darwin Kernel Version" | sed 's/^/KERNEL /'

export ASAN_OPTIONS=detect_leaks=0
arguments="serial=0 keepsyms=1"
load() { # load [NAME=VALUE]...
  env UVM_VMM_CACHE_LATER=0 "$@" "$src/kcload" "$d/kernel" media=11111111-2222-3333-4444-555555555555 "$arguments" "$d/memory" > "$d/registers" 2> "$d/said"
}
check() { python3 -I "$src/vmm/vmm/hv/tests/kcload_check.py" "$d/kernel" "$d/memory" "$d/registers" "$@"; }
echo "== as in the file"; load && check || failed=1; cat "$d/said"
echo "== without the zeroing"; load UVM_VMM_FRESH_MEMORY=1 && check 5 | grep -E "bytes changed|result" || failed=1; grep zeroing "$d/said"
one() { # one WHAT NAME=VALUE...: what a change says on this kernel
  local what=$1; shift
  load "$@"; local code=$?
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
python3 -I "$here/kext-facts.py" "$d/kernel" com.apple.nke.applicationfirewall com.apple.security.sandbox com.apple.driver.AppleMobileFileIntegrity
one "no firewall" UVM_VMM_TRIM=1 UVM_VMM_DROP_DRIVERS=com.apple.nke.applicationfirewall
python3 -I "$here/prelink-list.py" "$d/kernel" "$d/memory" || failed=1
find "$root" -path "*firewall*" -not -name "*.lproj*" 2> /dev/null | sed "s|$root||" | head -20
python3 -I -c 'import re,sys; print("STRINGS", *sorted({x.decode() for x in re.findall(rb"net\.alf[.a-z_0-9]*|alf[_a-z]*action[a-z_]*", open(sys.argv[1],"rb").read())}))' "$d/kernel"
one "library cache checked later" UVM_VMM_CACHE_LATER=1
one "no wait for the clock" UVM_VMM_CLOCK_LATER=1
one "start's code kept" UVM_VMM_KEEP_KLD=1
one "panic buffer not zeroed" UVM_VMM_FRESH_PANIC=1
one "whole region for the library cache" UVM_VMM_WHOLE_NEST=1
arguments=serial=0 one "symbols left out" UVM_VMM_LINKEDIT=0
one "drivers left out" UVM_VMM_TRIM=1 "UVM_VMM_KEXTS=$src/vmm/vmm/kernel/sets/product.txt"
arguments="serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2" one "all, as direct-boot.sh has them" UVM_VMM_CACHE_LATER=1 UVM_VMM_FRESH_MEMORY=1 UVM_VMM_PAGE_CHUNK=1 \
  UVM_VMM_PAGES_LATER=5000 UVM_VMM_PAGES_PRIORITY=20 UVM_VMM_FAST_IPI=1 UVM_VMM_SET=vm_page_bucket_count=131072,preheat_min_bytes=32768:262144 UVM_VMM_CLOCK_LATER=1 \
  UVM_VMM_KEEP_KLD=1 UVM_VMM_FRESH_PANIC=1 UVM_VMM_WHOLE_NEST=1 UVM_VMM_LINKEDIT=0 UVM_VMM_TRIM=1 "UVM_VMM_DROP_CLASSES=$classes" "UVM_VMM_KEXTS=$src/vmm/vmm/kernel/sets/product.txt"
grep -v "kernel collection at" "$d/said" | sed 's/^/SAID /'
python3 -I "$here/netkey-room.py" "$d/kernel" 2> /dev/null
echo "CHANGE network card names: $(python3 -I "$src/vmm/vmm/guest/netkey.py" "$d/kernel" com.apple.security.uvm-names-network-interfaces 2>&1 | tail -1 | sed "s|$d/||")"
[ $failed = 0 ] && echo "loader $v: good" || echo "loader $v: WRONG"
exit $failed
