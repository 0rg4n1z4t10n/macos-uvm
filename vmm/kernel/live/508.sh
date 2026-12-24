# UVM_VMM_LAZY_TIMER: timers that are set early enough stay as they are. First whether all of them still go off on time (guest/naps.c), without
# it and with it; then its time. Before that (near): locks close to the kernel's limit and above it, with the limit raised by process 1 and as Apple has it;
# nearly all of the memory for one program, and five that lock 500 MB each at once.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
naps() {
  local d=vm-hfs-$1-n; HELD=1 try "$1" n; [ -s "$d/ready.json" ] || return 1
  sudo python3 "$B/uvmctl.py" --vsock "$d" put -m 755 "$W/vmm/guest/build/naps" /tmp/naps
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 260 -- /tmp/naps 15.9 16.1 30 50 | tee "$main/log/naps-$1.txt"; down "hfs-$1-n"
}
near() {
  local d=vm-hfs-$1-w mb; HELD=1 FIRST=${2:-} try "$1" w; [ -s "$d/ready.json" ] || return 1
  for mb in 2600 2900; do sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 400 -- /tmp/memnow -n $mb | sed "s/^/NEAR $1 /"; done
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec -- /usr/sbin/sysctl vm.global_user_wire_limit vm.page_wire_count; down "hfs-$1-w"
}
near late; near now
export AFTER=500; FIRST=3600 try late all; FIRST=3600 try now all
FIRSTCMD='for i in 1 2 3 4 5; do /tmp/memnow -n 500 & done; wait' try late many; FIRSTCMD='for i in 1 2 3 4 5; do /tmp/memnow -n 500 & done; wait' try now many; unset AFTER
naps full; naps lazy && grep -q "50.0 s" "$main/log/naps-lazy.txt" && turns 3 full lazy
grep -h "kcboot: the timer" "$main/log/vmm-lazy-n.txt"; cat log/rows.txt
