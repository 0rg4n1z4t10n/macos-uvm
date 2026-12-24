# The new firmware and the smaller OpenCore config, one boot each.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
own=$OUT/bins/oc
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage)
"$T" uvmprof "${base[@]}" FWNAME=BHYVE-uvm-prof
"$T" uvm-minimal "${base[@]}" FWNAME=BHYVE-uvm-prof UVM_VMM_SMC=1 OC_LOG= OC_FLAGS=--minimal
"$T" uvm-ownoc "${base[@]}" FWNAME=BHYVE-uvm-prof UVM_VMM_SMC=1 OC_LOG= OC_FLAGS=--minimal OSXKVM="$own"
