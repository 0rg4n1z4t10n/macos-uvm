# Where the time to process 1 and through its start goes: a profile of Apple's kernel with chosen drivers on the direct boot, serial=0,
# and one boot with messages for the marks.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$main/kdkroot.txt"; mkdir -p prof
prof() { python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$PWD/prof/$1.prof" --kdk "$KDKROOT" --t0 "@prof/$1.t0" "${@:2}" 2>&1; }
direct apple-loaded marks-1 BOOT_ARGS=serial=3
for i in 1 2; do
  direct apple-loaded "prof-$i" UVM_VMM_PROF="$PWD/prof/$i.prof"; cp vm/t0 "prof/$i.t0"; "$B/vm-down.sh" > /dev/null 2>&1; sudo chown "$USER" prof/*
  prof "$i" --slice 0.1 --to 10 --top 25 > "$main/log/prof-$i.txt"; head -100 "$main/log/prof-$i.txt" | cut -c1-230
done
for s in "0.5 2.5" "2.5 4.2" "4.2 5.5" "5.5 6.5" "6.5 7.5" "7.5 9"; do
  set -- $s; echo "#### $1 to $2 s"; prof 1 --from "$1" --to "$2" --top 16 --no-timeline --folded f.txt; awk '{print $NF, $0}' f.txt | sort -rn | head -12 | cut -c1-420
done > "$main/log/prof-spans.txt" 2>&1; wc "$main/log/prof-spans.txt"
