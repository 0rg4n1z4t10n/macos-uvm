# 2 MB blocks through a second mapping, 1 MB off: starts, then 1000 MB for one program (memnow). made: two threads make them ahead, its first start writes the list.
grep -q "2048 KB of it, 1024 KB off *0x0" "$OUT/log/539.log" || { echo "539 says no"; exit 1; }
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export MEMNOW=1000 AFTER=240; try new+blocks a1; grep -q "ROW hfs-new+blocks-a1 *[0-9]" log/rows.txt || { tail -5 "$main/log/vmm-new+blocks-a1.txt"; exit 1; }
try new a1; TURN=b turns 3 new+blocks+made new new+blocks; grep -h "2 MB page" "$main"/log/vmm-*-[ab]?.txt; wc -l blocks.list; cat log/rows.txt
