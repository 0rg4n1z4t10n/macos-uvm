# Where all the time of the fastest start goes (vmm/kernel/trace.sh): Apple's shipped kernel, untraced starts between traced ones.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk || exit 1
plain a1; traced both-1 both; plain a2; traced kt-1 kt; plain a3; traced prof-1 prof; plain a4; traced both-2 both; cat log/rows.txt
