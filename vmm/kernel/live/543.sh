# Starts in turns: today's defaults, 2 MB blocks at their first use, made ahead by a list (made), and all of the others from 0.5 s on (rest500).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
try new+blocks+made l0; TURN=c turns 5 new new+blocks new+blocks+made new+blocks+made+rest500; grep -H "2 MB page\|of memory made" "$main"/log/vmm-*-c?.txt | sed 's/.*vmm-//'; python3 "$W/vmm/kernel/rows.py" log/rows.txt 2> /dev/null; cat log/rows.txt
