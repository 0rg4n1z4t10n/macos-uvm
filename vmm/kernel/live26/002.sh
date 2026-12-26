#starts 4
# VMMs killed with SIGKILL while their VMs fill memory. Not again on another Mac if it cost one.
ls "$OUT"/log/002-lost*.log > /dev/null 2>&1 && { echo "a Mac was lost in this script before"; exit 0; }
. "$GITHUB_WORKSPACE/vmm/kernel/product.sh"; build && hfs_disk || exit 1
kill_rounds; cat log/rows.txt
