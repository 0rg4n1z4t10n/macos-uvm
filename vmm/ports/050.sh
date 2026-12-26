# Where the mount's UUID is in the guest's device tree.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; mkdir -p two three; k=al
SHARES="two=$PWD/two
three=$PWD/three" boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
guest $k "ls -l /usr/sbin/ioreg; ioreg -lw0 -r -c AppleVirtIOFSDevice | head -60; echo; ioreg -lw0 | grep -B12 -A12 '\"two\"' | cut -c1-200" 2>&1 | tee ioreg.txt | head -90
"$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs
