# Where the time goes with everything together (settings.sh: best), one boot with samples.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
python3 -I "$K/linux/collection/kclist.py" "$main/kc/image.kc" 2>&1 | tail -5 | cut -c1-3000
. "$main/kdkroot.txt"; mkdir -p prof
best image prof-best UVM_VMM_PROF="$PWD/prof/best.prof"; cp vm/t0 prof/best.t0; uc exec -- /bin/cat /var/run/uvm-init.txt | tr '\n' ' '; echo; "$B/vm-down.sh" > /dev/null 2>&1; sudo chown "$USER" prof/*
prof() { python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$PWD/prof/best.prof" --kdk "$KDKROOT" --t0 @prof/best.t0 "$@" 2>&1; }
prof --no-timeline --to 12 --top 5 --spans 15 | cut -c1-150 > "$main/log/order-best.txt"
prof --slice 0.1 --to 12 --top 40 > "$main/log/prof-best.txt"
for s in "0.4 1.6" "1.6 2.6" "2.6 3.6" "3.6 4.6" "4.6 5.6" "5.6 6.6" "6.6 7.6"; do
  set -- $s; echo "#### $1 to $2 s"; prof --from "$1" --to "$2" --top 30 --no-timeline
done > "$main/log/spans-best.txt"
