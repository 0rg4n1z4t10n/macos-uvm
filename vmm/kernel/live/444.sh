# Where the time to process 1 goes, and why our kernel gets there sooner than Apple's with the same drivers: a profile of each and
# of the shipped collection on the direct boot, serial=0, and boots with messages for the marks.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$main/kdkroot.txt"; mkdir -p prof
kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' "$main/kernel-serial.txt"); nm -n "$kernel" > prof/ours.nm
prof() { python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$PWD/prof/$1.prof" --kdk "$KDKROOT" $([ "$1" = serial ] && echo "--sym kernel=$PWD/prof/ours.nm,$kernel") --t0 "@prof/$1.t0" "${@:2}" 2>&1; }
for k in image apple serial; do
  kc=$k-loaded; [ $k = image ] && kc=image
  [ $k = image ] || direct "$kc" "marks-$k" BOOT_ARGS=serial=3
  direct "$kc" "prof-$k" UVM_VMM_PROF="$PWD/prof/$k.prof"; cp vm/t0 "prof/$k.t0"; "$B/vm-down.sh" > /dev/null 2>&1; sudo chown "$USER" prof/*
  prof "$k" --no-timeline --to 10 --top 5 --spans 15 | cut -c1-150 > "$main/log/order-$k.txt"
  prof "$k" --slice 0.1 --to 10 --top 40 > "$main/log/prof-$k.txt"; wc "$main/log/prof-$k.txt"
  for s in "0.5 2.5" "2.5 4.2" "4.2 5.5" "5.5 6.5" "6.5 7.5" "7.5 9"; do
    set -- $s; echo "#### $1 to $2 s"; prof "$k" --from "$1" --to "$2" --top 16 --no-timeline --folded f.txt; awk '{print $NF, $0}' f.txt | sort -rn | head -12 | cut -c1-420
  done > "$main/log/spans-$k.txt" 2>&1
done
grep -A45 -i "self" "$main/log/prof-apple.txt" | head -45 | cut -c1-150
grep -hE "ml_wait_max_cpus|IOKitInitializeTime|IOFindBSDRoot|loadSecurityExtensions|bsd_init$|readStartupExtensions|load_init_program" "$main"/log/order-*.txt
