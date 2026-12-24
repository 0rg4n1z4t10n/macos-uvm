# Round 5 of script 463's comparison, the averages, and 1 GB filled and read back with both changes.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
late="serial=0 delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024"
try() {
  case $1 in
    plain) direct image "plain-$2" ;;
    args) direct image "args-$2" BOOT_ARGS="$late" ;;
    byte) direct image "byte-$2" UVM_VMM_FRESH_MEMORY=1 ;;
    all) direct image "all-$2" BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=1 ;;
  esac
}
round 5 plain args byte all; averages plain args byte all
direct image all-test BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=1 && "$K/memtest.sh"
"$B/vm-down.sh"
