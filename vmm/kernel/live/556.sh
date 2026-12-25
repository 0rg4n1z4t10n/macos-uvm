# Last, as it may cost the Mac: is a VM's memory gone for the next one when its VMM is killed with SIGKILL while the VM fills it?
ls "$OUT"/log/556-lost*.log > /dev/null 2>&1 && { echo "a Mac was lost in this script before"; exit 0; }
. "$GITHUB_WORKSPACE/vmm/kernel/product.sh"; build && hfs_disk || exit 1
kill_rounds; cat log/rows.txt
