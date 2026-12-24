# Apple's shipped collection on the direct boot: plain, with the arguments that set up most page structs later, with pmap_init's zeroing
# taken out of the loaded copy, and with both. Five rounds over scripts 445 to 448. First one boot with messages.
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make-hv.txt 2>&1 || { grep -B2 -A3 "error" log/make-hv.txt | head -30; exit 1; }
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
late="serial=0 delay_above_gb=1 max_valid_dma_addr=512"
try() {
  case $1 in
    plain) direct image "plain-$2" ;;
    args) direct image "args-$2" BOOT_ARGS="$late" ;;
    byte) direct image "byte-$2" UVM_VMM_FRESH_MEMORY=1 ;;
    all) direct image "all-$2" BOOT_ARGS="$late" UVM_VMM_FRESH_MEMORY=1 ;;
  esac
}
direct image all-log BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512" UVM_VMM_FRESH_MEMORY=1; grep -a "kcboot: " vm/vmm.err; grep -aE "pmap_startup|panic" vm/serial.log
[ -s vm/ready.json ] || { tail -c 1500 vm/serial.log; tail -5 vm/vmm.err; exit 1; }
grep -aq "taken out" vm/vmm.err || exit 1
round 1 plain args byte all; "$B/vm-down.sh"
