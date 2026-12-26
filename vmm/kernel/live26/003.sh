#starts 9
# Without uvm-mem, with one that ends and with one that never answers; then a few starts in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/product.sh"; build && hfs_disk || exit 1
keeper_gone; keeper 1024; TURN=t turns 3 new new+kept; keeper 0; cat log/rows.txt
