# One boot each: firmware flavours, run call, memory backing, OpenCore config.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
stock=$OSXKVM own=$OUT/bins/oc
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0)
"$T" full REBUILD=1 "${base[@]}" FWNAME=BHYVE
"$T" min "${base[@]}" FWNAME=BHYVE-min
"$T" min-until "${base[@]}" FWNAME=BHYVE-min UVM_VMM_RUN_UNTIL=1
"$T" min-until-sp "${base[@]}" FWNAME=BHYVE-min UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage
"$T" uvmprof "${base[@]}" FWNAME=BHYVE-uvm-prof
"$T" uvm-until "${base[@]}" FWNAME=BHYVE-uvm UVM_VMM_RUN_UNTIL=1
"$T" uvm-until-minimal "${base[@]}" FWNAME=BHYVE-uvm UVM_VMM_RUN_UNTIL=1 UVM_VMM_SMC=1 OC_LOG= OC_FLAGS=--minimal
"$T" uvm-until-ownoc "${base[@]}" FWNAME=BHYVE-uvm-prof UVM_VMM_RUN_UNTIL=1 UVM_VMM_SMC=1 OC_LOG= OC_FLAGS=--minimal OSXKVM="$own"
