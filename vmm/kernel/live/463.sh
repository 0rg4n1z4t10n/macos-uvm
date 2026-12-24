# Apple's shipped collection on the direct boot: plain, with the arguments that set up most page structs later, with pmap_init's zeroing
# taken out of the loaded copy, with keepsyms=1 (the kernel then keeps the collection's __LINKEDIT instead of freeing it page by page),
# and with all three. Five rounds over scripts 463 to 466. First one boot with messages, last what 462's profiles say about process 1.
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
direct image all-log BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024 keepsyms=1" UVM_VMM_FRESH_MEMORY=1; grep -a "kcboot: " vm/vmm.err; grep -aE "pmap_startup|panic" vm/serial.log
[ -s vm/ready.json ] || { tail -c 1500 vm/serial.log; tail -5 vm/vmm.err; exit 1; }
grep -aq "taken out" vm/vmm.err || exit 1
round 1 plain args byte keep all later; "$B/vm-down.sh"
prof() { python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$PWD/prof/$1.prof" --kdk "$KDKROOT" --t0 "@prof/$1.t0" "${@:2}" 2>&1; }
. "$main/kdkroot.txt"
for s in "image 8.4 10.7" "image 10.7 11.8" "image 11.8 12.9" "apple 6.7 7.7" "apple 7.7 8.7"; do
  set -- $s; echo "#### $1, $2 to $3 s"; prof "$1" --from "$2" --to "$3" --top 40 --no-timeline --folded f.txt; awk '{print $NF, $0}' f.txt | sort -rn | head -40 | cut -c1-420
done > "$main/log/process-1.txt"
prof image --no-timeline --to 15 --top 5 --spans 15 | cut -c1-150 > "$main/log/order-image-15.txt"; wc -l "$main/log/process-1.txt"
