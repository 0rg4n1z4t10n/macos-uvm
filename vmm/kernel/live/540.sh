# The fixed job (1000 MB used for the first time, 12 small C files compiled) with plain memory and with 2 MB blocks, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
job new+blocks j1; job new j1; job new j2; job new+blocks j2; grep -h "2 MB page" "$main"/log/vmm-*-j?.txt; cat log/rows.txt
