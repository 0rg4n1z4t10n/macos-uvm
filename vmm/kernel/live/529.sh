# The load test passed with mbuf_pool=64 (528). What does it save, and what do the new set and the product's set take on this Mac, a quick one (36 to 37 ms)?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest; TURN=q turns 5 new+ready+pool best new+ready; cat log/rows.txt
