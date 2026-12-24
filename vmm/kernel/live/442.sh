# Our kernel with the second versions of 0202 (memory that is zero already isn't zeroed) and 0201 (page structs above 256 MB later, in the
# background), and 0203. First the count, then five boots each in turns, then the memory check with both on.
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work; K="$GITHUB_WORKSPACE/vmm/kernel"
VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
APPLE_CORECRYPTO=1 VARIANT=mem PATCHES=$(echo "$K"/patches/0001-*.patch "$K"/patches/0002-*.patch "$K"/patches/020[123]-*.patch) "$K/build-xnu.sh" > kernel-mem.txt 2> log/xnu-build-mem.txt || { tail -30 log/xnu-build-mem.txt | cut -c1-300; exit 1; }
"$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-mem.txt)" "$K/sets/loaded.txt" kc/mem-loaded.kc > log/mkkc-mem.txt 2>&1 || { tail -20 log/mkkc-mem.txt | cut -c1-300; exit 1; }
. "$K/direct.sh"
direct mem-loaded count-1 BOOT_ARGS="serial=3 fresh_memory=2" UVM_VMM_FRESH_MEMORY=1; grep -a "fresh_memory: " vm/serial.log | tee fresh.txt; grep -a "kcboot: " vm/vmm.err
grep -q "fresh_memory: 0 of" fresh.txt || exit 1
late="serial=0 delay_above_mb=256 delayed_low=1"
try() {
  case $1 in
    ref) direct mem-loaded "ref-$2" ;;
    skip) direct mem-loaded "skip-$2" UVM_VMM_FRESH_MEMORY=1 ;;
    late) direct mem-loaded "late-$2" BOOT_ARGS="$late" ;;
    both) direct mem-loaded "both-$2" BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=1 ;;
  esac
}
turns 5 ref skip late both
direct mem-loaded both-test BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=1 && "$K/memtest.sh"
"$B/vm-down.sh"
