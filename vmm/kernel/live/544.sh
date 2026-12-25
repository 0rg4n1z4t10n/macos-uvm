# The same without the holding process: each VM takes its own 2 MB pages (fast), or takes them all from 0.5 s on (rest500).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=e turns 3 fast new fast+rest500; job fast+rest500 j7; job fast j7; job new j7; supply
grep -H "2 MB page\|of memory made" "$main"/log/vmm-fast*.txt | sed 's/.*vmm-//'; cat log/rows.txt
