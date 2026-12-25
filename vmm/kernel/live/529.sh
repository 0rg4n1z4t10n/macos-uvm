# On a quick Mac (36 to 37 ms) the kept kernel arrives 0.10 s sooner (0.055 s after the VMM's start, 0.154 without) and has lost all of it by pmap_init: 0.61 s against 0.60
# (529-lost2). A page of the file that the kernel first reads and then writes leaves the VM twice. Does copying the writable parts beforehand help (own), or reading
# the whole file with four threads (whole)? new makes the kernel afresh. 0 is the start that keeps the file.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest; for k in new+ready new+ready+own new+ready+whole; do try "$k" q0; done; TURN=q turns 5 new+ready new+ready+own new+ready+whole new
grep -h "copied beforehand" "$main"/log/vmm-*own-q1.txt; grep -h "kernel prepared" "$main"/log/vmm-*-q[1-5].txt; cat log/rows.txt
