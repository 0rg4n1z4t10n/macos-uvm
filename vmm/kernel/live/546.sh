# One large entry for each 2 MB block (large): earlier starts with them lost their Mac, so last, and not again if this one does.
ls "$OUT"/log/546-lost* 2> /dev/null && exit
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
try new+large z1; try fast z1; try new+large z2; try fast z2; job new+large z3; cat log/rows.txt
