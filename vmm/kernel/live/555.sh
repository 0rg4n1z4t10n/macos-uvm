# After 554 on a slow Mac, or on a new Mac when that one was lost: from VM to VM, and without uvm-mem.
. "$GITHUB_WORKSPACE/vmm/kernel/product.sh"; build && hfs_disk || exit 1
if [ "$(cat class 2> /dev/null)" != other ]; then vm_to_vm; keeper_gone; fi
cat log/rows.txt
