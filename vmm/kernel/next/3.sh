# Rounds 3 and 4 of script next/1's comparison.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
late="serial=0 delay_above_mb=256 delayed_low=1"
try() {
  case $1 in
    ref) direct mem-loaded "ref-$2" UVM_VMM_FRESH_MEMORY=0 ;;
    skip) direct mem-loaded "skip-$2" UVM_VMM_FRESH_MEMORY=1 ;;
    late) direct mem-loaded "late-$2" BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=0 ;;
    both) direct mem-loaded "both-$2" BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=1 ;;
  esac
}
round 3 ref skip late both; round 4 ref skip late both; "$B/vm-down.sh"
