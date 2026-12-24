#!/bin/bash
# Makes the collections with our kernel in $OUT/kc, unless they're there: with patches 0001 and 0002 (serial), and with 0201, 0202 and
# 0203 as well (mem), each with the 79 drivers that recovery loads. Usage: ours.sh [serial|mem]...
cd "$OUT" || exit 1
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work APPLE_CORECRYPTO=1; K="$GITHUB_WORKSPACE/vmm/kernel"
VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1
for v in "$@"; do
  [ -f "kc/$v-loaded.kc" ] && continue
  p=$(echo "$K"/patches/0001-*.patch "$K"/patches/0002-*.patch); [ "$v" = mem ] && p="$p $(echo "$K"/patches/020[123]-*.patch)"
  VARIANT=$v PATCHES=$p "$K/build-xnu.sh" > "kernel-$v.txt" 2> "log/xnu-build-$v.txt" || { tail -30 "log/xnu-build-$v.txt" | cut -c1-300; exit 1; }
  "$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' "kernel-$v.txt")" "$K/sets/loaded.txt" "kc/$v-loaded.kc" > "log/mkkc-$v.txt" 2>&1 || { tail -20 "log/mkkc-$v.txt" | cut -c1-300; rm -f "kc/$v-loaded.kc"; exit 1; }
done
ls -la kc/*.kc
