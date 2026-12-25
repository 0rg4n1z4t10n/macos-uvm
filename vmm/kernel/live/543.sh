# On a Mac that has just started: how many 2 MB pages it can give (hvmap count), starts in turns with them (fast), all of them taken from 0.5 s on (rest500), and today's defaults (new); then the fixed job.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
"$OUT/hvmap" count 4096 | tail -1
TURN=d turns 3 fast new fast+rest500
job fast+rest500 j4; job new j4; job fast j5; job fast+rest500 j5; job new j5; "$OUT/hvmap" count 4096 | tail -1
grep -H "2 MB page\|of memory made" "$main"/log/vmm-fast*.txt | sed 's/.*vmm-//'; cat log/rows.txt
