# Where does the direct kernel boot stop? Our kernel with prints (patch 0100) and the recovery's full set of drivers.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work
"$GITHUB_WORKSPACE/vmm/kernel/kcboot-trace.sh"
