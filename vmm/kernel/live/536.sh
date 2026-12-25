# The real guest with 2 MB blocks of memory, made at their first use, or by two threads ahead of it (made; its first start writes the list): start, then 1000 MB for one program (memnow).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export MEMNOW=1000 AFTER=240; TURN=a turns 1 new+blocks new; TURN=b turns 3 new+blocks+made new new+blocks; grep -h "2 MB page" "$main"/log/vmm-*-[ab]?.txt; wc -l blocks.list; cat log/rows.txt
