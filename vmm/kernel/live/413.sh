# Two changes from the Linux kernel thread on the direct boot. late (0201): page structs above 256 MB set up later, in the background.
# fresh (0202): tables in memory that is zero already aren't cleared. First a check that it is zero, then five boots each in turns.
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work; K="$GITHUB_WORKSPACE/vmm/kernel"
VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
APPLE_CORECRYPTO=1 VARIANT=patched PATCHES=$(echo "$K"/patches/0001-*.patch "$K"/patches/0002-*.patch "$K"/patches/0201-*.patch "$K"/patches/0202-*.patch) "$K/build-xnu.sh" kernel > kernel-mem.txt 2> log/xnu-build-mem.txt || { tail -30 log/xnu-build-mem.txt | cut -c1-300; exit 1; }
"$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-mem.txt)" "$K/sets/loaded.txt" kc/mem-loaded.kc > log/mkkc-mem.txt 2>&1 || { tail -20 log/mkkc-mem.txt | cut -c1-300; exit 1; }
. "$K/direct.sh"
late="delay_above_mb=256 delayed_low=1"
direct mem-loaded check-1 BOOT_ARGS="serial=3 fresh_memory=2"; grep -a "fresh_memory: " vm/serial.log | tee fresh.txt
if grep -q "fresh_memory: 0 of" fresh.txt; then names="ref late fresh both"; else names="ref late"; fi
try() {
  case $1 in
    ref) direct mem-loaded "ref-$2" ;;
    late) direct mem-loaded "late-$2" BOOT_ARGS="serial=0 $late" ;;
    fresh) direct mem-loaded "fresh-$2" BOOT_ARGS="serial=0 fresh_memory=1" ;;
    both) direct mem-loaded "both-$2" BOOT_ARGS="serial=0 $late fresh_memory=1" ;;
  esac
}
turns 5 $names
echo "== in the last guest: 1 GB filled and read back"
uc exec --timeout 200 -- /usr/bin/perl -e '$n = 1024; for (0..$n-1) { $m[$_] = pack("N", $_ * 2654435761 % 4294967296) x 262144 } $bad = 0; for (0..$n-1) { $bad++ if $m[$_] ne pack("N", $_ * 2654435761 % 4294967296) x 262144 } print "$n MB, $bad bad\n"'
uc exec -- /usr/bin/vm_stat | head -8; uc exec -- /usr/sbin/sysctl hw.memsize vm.pages vm.page_free_count vm.page_free_target
"$B/vm-down.sh"
