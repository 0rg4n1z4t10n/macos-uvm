#starts 10
# uvm-mem as it would be merged (product.sh), on a Mac with macOS 26: does the VM start at all, then from VM to VM.
. "$GITHUB_WORKSPACE/vmm/kernel/product.sh"; sw_vers; build && hfs_disk || exit 1
for i in 1 2 3; do speed "alone-$i"; done; try new a1; [ -s vm-hfs-new-a1/ready.json ] || { echo "no start even without uvm-mem"; exit 1; }
vm_to_vm; cat log/rows.txt
