# No new VM: on the VM 058 left running (virtio-blk), does macOS take the disks for solid-state?
pgrep -f uvm-vmm-core > /dev/null || { echo "no VM running"; exit 0; }
sudo python3 "$GITHUB_WORKSPACE/vmm/ci/uvmctl.py" --vsock "$OUT/vm" exec --timeout 30 -- /bin/sh -c 'ioreg -r -c IOBlockStorageDevice -l -w0 | grep -i "class\|Device Characteristics\|Protocol Characteristics" | cut -c1-300; for d in disk0 disk1 disk2; do diskutil info $d 2>/dev/null | grep -i "Device / Media Name\|Protocol\|Solid State"; done'
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
