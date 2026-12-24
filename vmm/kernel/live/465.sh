# Memory filled and read back with everything together, without and with the later page setup; then round 4 of script 463's comparison.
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
for t in all later; do
  if [ $t = all ]; then direct image all-fill BOOT_ARGS="$late keepsyms=1" UVM_VMM_FRESH_MEMORY=1; else quick image later-fill; fi
  [ -s vm/ready.json ] || continue
  SECONDS=0; "$K/memtest.sh"; echo "$t: 1 GB, $SECONDS s"; SECONDS=0; "$K/memtest.sh" 2560; echo "$t: 2.5 GB, $SECONDS s"
  uc exec -- /usr/sbin/sysctl kern.memorystatus_vm_pressure_level vm.swapusage 2>&1 | head -3
done
round 4 plain args byte keep all later
"$B/vm-down.sh"
