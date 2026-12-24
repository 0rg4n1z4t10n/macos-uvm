# Where the time to process 1 goes with Apple's kernel: a profile of the shipped collection and of the one with 79 drivers on the
# direct boot, serial=0, and a boot of each with messages for the marks. First two plain boots of each with their steps. PROFILE says which; script 472 does ours.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$main/kdkroot.txt"; mkdir -p prof
[ -f "$main/kernel-serial.txt" ] && kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' "$main/kernel-serial.txt") && nm -n "$kernel" > prof/ours.nm
prof() { python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$PWD/prof/$1.prof" --kdk "$KDKROOT" $([ "$1" = serial ] && echo "--sym kernel=$PWD/prof/ours.nm,$kernel") --t0 "@prof/$1.t0" "${@:2}" 2>&1; }
[ -n "${PROFILE:-}" ] || for i in 1 2; do direct image "split-$i"; direct apple-loaded "split79-$i"; done
for k in ${PROFILE:-image apple}; do
  kc=$k-loaded; [ $k = image ] && kc=image
  direct "$kc" "marks-$k" BOOT_ARGS=serial=3
  direct "$kc" "prof-$k" UVM_VMM_PROF="$PWD/prof/$k.prof"; cp vm/t0 "prof/$k.t0"; uc exec -- /bin/cat /var/run/uvm-init.txt | tr '\n' ' '; echo; "$B/vm-down.sh" > /dev/null 2>&1; sudo chown "$USER" prof/*
  prof "$k" --no-timeline --to 10 --top 5 --spans 15 | cut -c1-150 > "$main/log/order-$k.txt"
  prof "$k" --slice 0.1 --to 10 --top 40 > "$main/log/prof-$k.txt"; wc "$main/log/prof-$k.txt"
  x=$(awk '/ (load_init_program|bsdinit_task)$/ {print $1; exit}' "$main/log/order-$k.txt"); x=${x:-6.3}
  for s in "$x $(echo "$x + 1" | bc)" "$(echo "$x + 1" | bc) $(echo "$x + 2.2" | bc)" "0.5 2.5" "2.5 4.2" "4.2 5.5" "5.5 6.5" "6.5 7.5" "7.5 9"; do
    set -- $s; echo "#### $1 to $2 s"; prof "$k" --from "$1" --to "$2" --top 24 --no-timeline --folded f.txt; awk '{print $NF, $0}' f.txt | sort -rn | head -20 | cut -c1-420
  done > "$main/log/spans-$k.txt" 2>&1
done
grep -hE "ml_wait_max_cpus|IOKitInitializeTime|IOFindBSDRoot|loadSecurityExtensions|bsd_init$|readStartupExtensions|load_init_program" "$main"/log/order-*.txt
