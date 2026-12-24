# Round 5 of script 463's comparison, the averages, 1 GB filled and read back with everything together, and a profile of that.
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
. "$main/kdkroot.txt"; mkdir -p prof
quick image prof-quick UVM_VMM_PROF="$PWD/prof/quick.prof"; cp vm/t0 prof/quick.t0; uc exec -- /bin/cat /var/run/uvm-init.txt | tr '\n' ' '; echo; "$B/vm-down.sh" > /dev/null 2>&1; sudo chown "$USER" prof/*
prof() { python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$PWD/prof/quick.prof" --kdk "$KDKROOT" --t0 @prof/quick.t0 "$@" 2>&1; }
prof --no-timeline --to 12 --top 5 --spans 15 | cut -c1-150 > "$main/log/order-quick.txt"
prof --slice 0.1 --to 12 --top 40 > "$main/log/prof-quick.txt"
for s in "0.4 1.7" "1.7 2.8" "2.8 3.8" "3.8 4.8" "4.8 5.8" "5.8 6.8"; do
  set -- $s; echo "#### $1 to $2 s"; prof --from "$1" --to "$2" --top 30 --no-timeline --folded f.txt; awk '{print $NF, $0}' f.txt | sort -rn 2> /dev/null | head -30 | cut -c1-420
done > "$main/log/spans-quick.txt"
