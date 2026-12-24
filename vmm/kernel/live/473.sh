# Where our kernel is quicker than Apple's: a profile of each, same 79 drivers, the VMM's default settings.
"$GITHUB_WORKSPACE/vmm/kernel/ours.sh" serial || exit 1
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"; . "$main/kdkroot.txt"; mkdir -p prof
kernel=$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' "$main/kernel-serial.txt"); nm -n "$kernel" > prof/ours.nm
prof() { python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$PWD/prof/$1.prof" --kdk "$KDKROOT" $([ "$1" = serial ] && echo "--sym kernel=$PWD/prof/ours.nm,$kernel") --t0 "@prof/$1.t0" "${@:2}" 2>&1; }
for k in apple serial; do
  quick "$k-loaded" "prof-$k" UVM_VMM_PROF="$PWD/prof/$k.prof"; cp vm/t0 "prof/$k.t0"; "$B/vm-down.sh" > /dev/null 2>&1; sudo chown "$USER" prof/*
  prof "$k" --no-timeline --to 10 --top 5 --spans 8 | cut -c1-150 > "$main/log/order-$k.txt"
  prof "$k" --slice 0.1 --to 10 --top 60 > "$main/log/prof-$k.txt"
  for s in "0.4 1.4" "1.4 2.4" "2.4 3.4" "3.4 4.4" "4.4 5.4" "5.4 6.4" "6.4 7.4"; do
    set -- $s; echo "#### $1 to $2 s"; prof "$k" --from "$1" --to "$2" --top 40 --no-timeline
  done > "$main/log/spans-$k.txt"
done
