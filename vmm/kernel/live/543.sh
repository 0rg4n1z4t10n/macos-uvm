# On a Mac that has just started: how many 2 MB pages it can give (supply). A process that holds 3 GB of them for the VMs to come (kept), against today's defaults (new): starts in turns, then the fixed job.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
supply; keeper 3072
TURN=d turns 3 new+kept new
job new+kept j4; job new j4; job new+kept j5; job new j5; job new+kept j6; keeper 0; supply
cat "$main/log/keeper.txt"; grep -H "2 MB page\|of memory\|keeper" "$main"/log/vmm-new+kept*.txt | sed 's/.*vmm-//'; cat log/rows.txt
