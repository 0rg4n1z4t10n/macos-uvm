# 2 MB blocks lined up, each in two parts so that they become small entries: starts, then 1000 MB for one program (memnow). made: two threads make them ahead, its first start writes the list.
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvmap "$T/hvmap.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvmap && ./hvmap parts || exit 1
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export MEMNOW=1000 AFTER=240; TURN=a turns 1 new+blocks new; TURN=b turns 3 new+blocks+made new new+blocks; grep -h "2 MB page" "$main"/log/vmm-*-[ab]?.txt; wc -l blocks.list; cat log/rows.txt
