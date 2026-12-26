# UVM_VMM_LAZY_TIMER: whether every timer still goes off on time (guest/naps.c), without it and with it, and its time.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
naps() {
  local d=vm-hfs-$1-n; HELD=1 try "$1" n; [ -s "$d/ready.json" ] || return 1
  sudo python3 "$B/uvmctl.py" --vsock "$d" put -m 755 "$W/vmm/guest/build/naps" /tmp/naps
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 260 -- /tmp/naps 15.9 16.1 30 50 | tee "$main/log/naps-$1.txt"; down "hfs-$1-n"
}
naps best; naps best+lazy && grep -q "50.0 s" "$main/log/naps-best+lazy.txt" && turns 3 best best+lazy
grep -h "kcboot: the timer" "$main/log/vmm-best+lazy-n.txt"; cat log/rows.txt
