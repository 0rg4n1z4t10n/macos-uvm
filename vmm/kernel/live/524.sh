# The product's set (best) against new: cut (521), nest (no page tables for the last GB of the library cache's region) and the kept kernel; and with low256 too, half the
# page structs at the start. In 524-lost3, an ordinary Mac, new with low256 took 4.18, 4.14, 2.81, 2.44 s against 3.30, 3.08, 3.46, 2.90, slow from the drivers on, as low256
# was in 515: does it cost time there? Without AppleRTC altogether the kernel stops before process 1, so the driver stays.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export FIRSTCMD='date -u; /usr/sbin/sysctl kern.boottime' EXTRA=+nest
try new+ready e0; TURN=e turns 5 new+ready best new+ready+low256; cat log/rows.txt
