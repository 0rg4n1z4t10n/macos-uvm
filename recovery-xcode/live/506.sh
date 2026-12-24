# Two of the VM's four disks are missing: what the VMM and the VM say about them.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
ps axww -o command | grep "[u]vm-vmm-core -A" | head -1 | cut -c1-900; cat vm/start.log; tail -30 vm/vmm.err
g 'ls /dev/disk*; ioreg -rw0 -c IOBlockStorageDevice | grep -E "Protocol|Physical|class" | cut -c1-300; ioreg -rw0 -c IOPCIDevice | grep -E "^\+-o|\"IOName\"|pcidebug" | cut -c1-200; ioreg -w0 -l -c IOMedia | grep -E "BSD Name|\"Size\"|Preferred Block" ; dmesg | grep -iE "virtio|disk|media" | tail -20'
