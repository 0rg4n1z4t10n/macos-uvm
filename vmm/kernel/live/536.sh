# The real guest with 2 MB blocks of memory, made at their first use: start, then 1000 MB for one program (memnow).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export MEMNOW=1000 AFTER=240; TURN=a turns 2 new+blocks new; grep -h "2 MB page" "$main"/log/vmm-*-a?.txt; cat log/rows.txt
