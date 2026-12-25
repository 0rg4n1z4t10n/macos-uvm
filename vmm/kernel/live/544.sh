# What is left of a start with 2 MB blocks (fast): the VMM's samples. Then the fixed job while the Mac has few 2 MB pages left (hvmap count), against today's defaults.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1; rm -f blocks.list
"$OUT/hvmap" count 3000 | tail -1
KIND=prof try fast p
job fast j4; job new j4; job fast j5; job new j5; grep -H "2 MB page\|blocks of memory" "$main"/log/vmm-fast-j?.txt | sed 's/.*vmm-//'; cat log/rows.txt
