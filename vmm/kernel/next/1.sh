# Our kernel with the second versions of 0202 (skip: memory that is zero already isn't zeroed) and 0201 (late: page structs above 256 MB
# in the background). First the count of pages that weren't zero, then round 1 of 5, over scripts next/1 to 4.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
direct mem-loaded count-1 BOOT_ARGS="serial=3 fresh_memory=2" UVM_VMM_FRESH_MEMORY=1; grep -a "fresh_memory: " vm/serial.log | tee fresh.txt; grep -a "kcboot: " vm/vmm.err
grep -q "fresh_memory: 0 of" fresh.txt || exit 1
late="serial=0 delay_above_mb=256 delayed_low=1"
try() {
  case $1 in
    ref) direct mem-loaded "ref-$2" UVM_VMM_FRESH_MEMORY=0 ;;
    skip) direct mem-loaded "skip-$2" UVM_VMM_FRESH_MEMORY=1 ;;
    late) direct mem-loaded "late-$2" BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=0 ;;
    both) direct mem-loaded "both-$2" BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=1 ;;
  esac
}
round 1 ref skip late both; "$B/vm-down.sh"
