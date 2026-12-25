# The real guest with one large entry in its tables for each 2 MB block. Earlier starts with 2 MB pages lost their Mac, so not again if this one did.
ls "$OUT"/log/538-lost* 2> /dev/null && exit
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
job new+large k1; job new+blocks k1; job new+large k2; job new+blocks k2; cat log/rows.txt
