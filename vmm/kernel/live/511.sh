# While five programs lock 500 MB each at once, the agent gave no answer for 15 s in 509, with either timing of the page setup (three of four starts). Does it come back, and how
# long does each answer take? Then UVM_VMM_LAZY_TIMER: whether every timer still goes off on time (guest/naps.c), without it and with it, and its time.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
alive() {
  local d=vm-hfs-$1-v i t; HELD=1 try "$1" v; [ -s "$d/ready.json" ] || return 1
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 200 -- /bin/sh -c "for i in 1 2 3 4 5; do /tmp/memnow -n 500 & done > /tmp/locks 2>&1; sleep 1" &
  for i in $(seq 40); do t=$(python3 -c 'import time; print(time.time())'); sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 60 -- /usr/bin/uptime > alive.txt 2>&1
    python3 -c 'import sys, time; print("ALIVE", sys.argv[1], sys.argv[2], "%.1f s" % (time.time() - float(sys.argv[3])), open("alive.txt").read().strip()[-90:])' "$1" "$i" "$t"; sleep 2; done
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 60 -- /bin/sh -c 'cat /tmp/locks; vm_stat | head -8; /usr/sbin/sysctl kern.memorystatus_level'; kill %1 2> /dev/null; down "hfs-$1-v"
}
alive full
naps() {
  local d=vm-hfs-$1-n; HELD=1 try "$1" n; [ -s "$d/ready.json" ] || return 1
  sudo python3 "$B/uvmctl.py" --vsock "$d" put -m 755 "$W/vmm/guest/build/naps" /tmp/naps
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 260 -- /tmp/naps 15.9 16.1 30 50 | tee "$main/log/naps-$1.txt"; down "hfs-$1-n"
}
naps full; naps lazy && grep -q "50.0 s" "$main/log/naps-lazy.txt" && turns 2 full lazy
grep -h "kcboot: the timer" "$main/log/vmm-lazy-n.txt"; cat log/rows.txt
