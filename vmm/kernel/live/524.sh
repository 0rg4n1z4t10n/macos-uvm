# The product's set (best) against everything new that works: cut (521: 3.54 s in the middle against 3.99 on a slow Mac), and new, which adds
# nest: no page tables for the last GB of the library cache's region, and low256: 256 MB of page structs at the start instead of 512; with the kept kernel (523: 2.90 s in the
# middle against 3.42). Pages in 524-lost: cut+nest 15,848, cut+low256 15,258. Without AppleRTC altogether the kernel stops before process 1, so the driver stays.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRSTCMD='date -u; /usr/sbin/sysctl kern.boottime' EXTRA=+nest+low256
try new+ready d0; TURN=d turns 5 best new+ready cut; pages new+ready; cat log/rows.txt
