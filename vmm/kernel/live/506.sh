# The two smaller tables one by one and together on top of the full set, and 2048 disk buffers instead of 21,000. clump2: the kernel takes a freed
# page again before a never used one only once all 4 pages of its 16 KB are free, here 2 of 8 KB. A program with 200 MB runs twice: is the second faster?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRST=200 MEMNOW=200 AFTER=120; TURN=g turns 1 full clump2; unset FIRST MEMNOW AFTER
TURN=b turns 3 full hash low hash+low buf clump2; cat log/rows.txt
