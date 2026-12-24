# The two smaller tables (page structs for 512 or 256 MB) one by one on top of the full set, and 2048 disk buffers instead of 21,000. Then two boot arguments that let
# the kernel take freed pages again before never used ones: by default each processor keeps up to colors * 64 pages of its own (here colors is
# 32, so 8 MB) and fetches the next ones by colour, and a freed page counts as good as new only once all 4 of its 16 KB are free.
# colors1: one colour; clump2: 2 pages. A program with 200 MB runs twice: is the second faster?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=b turns 3 full hash low low256 buf
export FIRST=200 MEMNOW=200 AFTER=120; TURN=g turns 1 full colors1+clump2; unset FIRST MEMNOW AFTER
TURN=c turns 3 full colors1 colors1+clump2; cat log/rows.txt
