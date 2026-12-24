# Round 5 of script 463's comparison, the averages, and 1 GB filled and read back with both changes.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
late="serial=0 delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024"
try() {
  case $1 in
    plain) direct image "plain-$2" ;;
    args) direct image "args-$2" BOOT_ARGS="$late" ;;
    byte) direct image "byte-$2" UVM_VMM_FRESH_MEMORY=1 ;;
    keep) direct image "keep-$2" BOOT_ARGS="serial=0 keepsyms=1" ;;
    all) direct image "all-$2" BOOT_ARGS="$late keepsyms=1" UVM_VMM_FRESH_MEMORY=1 ;;
    later) direct image "later-$2" BOOT_ARGS="$late keepsyms=1" UVM_VMM_FRESH_MEMORY=1 UVM_VMM_PAGES_LATER=5000 ;;
  esac
}
round 5 plain args byte keep all later; averages plain args byte keep all later
direct image later-test BOOT_ARGS="$late keepsyms=1" UVM_VMM_FRESH_MEMORY=1 UVM_VMM_PAGES_LATER=5000 && "$K/memtest.sh"
"$B/vm-down.sh"
