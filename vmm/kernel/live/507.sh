# Two boot arguments that let
# the kernel take freed pages again before never used ones: by default each processor keeps up to colors * 64 pages of its own (here colors is
# 32, so 8 MB) and fetches the next ones by colour, and a freed page counts as good as new only once all 4 of its 16 KB are free.
# colors1: one colour; reuse: that and clumps of 2 pages. A program with 200 MB runs twice: is the second faster?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRST=200 MEMNOW=200 AFTER=120; TURN=g turns 1 full reuse; unset FIRST MEMNOW AFTER
TURN=c turns 2 full colors1 reuse; cat log/rows.txt
