# The fixed job (1000 MB used for the first time, 12 small C files compiled) with plain memory and with 2 MB blocks, in turns, after the files were dropped from the Mac's memory.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
job new+blocks+made j1; sudo purge; job new+blocks+made j2; job new j2; job new j3; sudo purge; job new+blocks+made j3; grep -h "2 MB page\|blocks of memory" "$main"/log/vmm-*-j?.txt; cat log/rows.txt
