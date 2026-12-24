# Right after the first command, while 3 GB of the memory aren't set up yet: does mlock work, and 1.2 GB for one program?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk || exit 1
export MEMNOW=1200 AFTER=240; TURN=m turns 1 full thread now; grep AFTER log/rows.txt
