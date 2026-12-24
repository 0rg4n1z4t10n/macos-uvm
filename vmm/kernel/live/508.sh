# UVM_VMM_LAZY_TIMER: timers that are set early enough stay as they are. First whether all of them still go off on time (guest/naps.c), without
# it and with it; then its time. Before that (near): locks close to the kernel's limit and above it, with the limit raised and as Apple has it.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
naps() {
  local d=vm-hfs-$1-n; HELD=1 try "$1" n; [ -s "$d/ready.json" ] || return 1
  sudo python3 "$B/uvmctl.py" --vsock "$d" put -m 755 "$W/vmm/guest/build/naps" /tmp/naps
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 260 -- /tmp/naps 15.9 16.1 30 50 | tee "$main/log/naps-$1.txt"; down "hfs-$1-n"
}
near() {
  local d=vm-hfs-$1-w mb; HELD=1 FIRST=$2 try "$1" w; [ -s "$d/ready.json" ] || return 1
  for mb in 2600 2900; do sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 400 -- /tmp/memnow -n $mb | sed "s/^/NEAR $1 /"; done; down "hfs-$1-w"
}
near late -r; near now
naps full; naps lazy && grep -q "50.0 s" "$main/log/naps-lazy.txt" && turns 3 full lazy
grep -h "kcboot: the timer" "$main/log/vmm-lazy-n.txt"; cat log/rows.txt
