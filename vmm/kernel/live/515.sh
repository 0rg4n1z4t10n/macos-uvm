# Four more cuts on top of the product's set, from its trace (514): the page tables that vstart() zeroes and hardly uses (tables), the start's own code that the kernel gives back
# page by page with a message to every processor each time (kld), two log buffers for each processor instead of nine (logs), 256 MB of page structs instead of 512 (low256).
# Each alone, with its pages, then all of them (next) against the set (best).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
pages best+tables best+kld best+logs best+low256 next; grep -h "zeroing of\|start stay" "$main"/log/vmm-*-p.txt | sort | uniq -c; TURN=w turns 5 best next; cat log/rows.txt
