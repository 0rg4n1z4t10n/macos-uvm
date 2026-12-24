# Disks in slots 9 and higher had no interrupt route in the ACPI tables, so macOS left a third disk unregistered. With the
# fix (taken from the branch into this session's tree): one start with the base and eight more disks, counted in the guest.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"
git -C "$W" fetch -q origin claude/project-thread-zzi2w0 && git -C "$W" checkout -q FETCH_HEAD -- vmm/hv vmm/tools/uvm-start.c
git -C "$W" log -1 --format='VMM from %h %s' FETCH_HEAD | cut -c1-100
build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
export NETKEY=$KEY NET=1
guard
for i in 1 2 3 4 5 6 7 8; do mkfile -n 64m "extra$i.img"; done
DISKS="extra1.img extra2.img:ro extra3.img extra4.img extra5.img extra6.img extra7.img extra8.img" boot disks "$B/uvm-start" base/disk.img vm-disks
guest disks "ls /dev | grep -c '^disk[0-9]*\$'; ioreg -r -c AppleVirtIOBlockStorageDevice | grep -c 'AppleVirtIOBlockStorageDevice.*, registered'; ioreg -r -c AppleVirtIOBlockStorageDevice | grep -c '!registered'" 2> /dev/null |
  tr '\n' ' ' | sed 's/^/DISKS whole disks, registered, unregistered: /'; echo
grep -a "virtio-blk" "vm-disks/vmm.err" | head -3
down disks
