# Can most+link become the default? Its page structs come 5 s later and process 1 raises the limit for wired memory meanwhile. Locks close to the
# kernel's limit and above it, nearly all of the memory for one program, and five that lock 500 MB each at once: the same answers as with Apple's timing (most+link+apple)?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
near() {
  local d=vm-hfs-$1-w mb; HELD=1 FIRST=${2:-} try "$1" w; [ -s "$d/ready.json" ] || return 1
  for mb in 2600 2900; do sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 400 -- /tmp/memnow -n $mb | sed "s/^/NEAR $1 /"; done
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec -- /usr/sbin/sysctl vm.global_user_wire_limit vm.page_wire_count; down "hfs-$1-w"
}
A=most+link; near $A; near $A+apple
export AFTER=500; for s in $A $A+apple; do FIRST=3600 try $s all; FIRSTCMD='for i in 1 2 3 4 5; do /tmp/memnow -n 500 & done; wait' try $s many; done; cat log/rows.txt
