# uvm-mem as it would be merged (product.sh), on a Mac with macOS 26: does the VM start at all, from VM to VM, without uvm-mem, and a few starts in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/product.sh"; sw_vers; build && hfs_disk || exit 1
for i in 1 2 3; do speed "alone-$i"; done; try new a1; [ -s vm-hfs-new-a1/ready.json ] || { echo "no start even without uvm-mem"; exit 1; }
vm_to_vm; keeper_gone; keeper 1024; TURN=t turns 3 new new+kept; keeper 0; cat log/rows.txt
