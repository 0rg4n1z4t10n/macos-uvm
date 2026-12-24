# The new firmware and the smaller OpenCore, then BHYVE-min for comparison; plain guest memory and hv_vcpu_run (four of my Macs were lost, all in a VM with hv_vcpu_run_until).
own=$OUT/bins/oc
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0)
"$T" uvm-a "${base[@]}" FWNAME=BHYVE-uvm-prof
"$T" uvm-minimal-a "${base[@]}" FWNAME=BHYVE-uvm-prof OC_LOG= OC_FLAGS=--minimal
"$T" uvm-ownoc-a "${base[@]}" FWNAME=BHYVE-uvm-prof OC_LOG= OC_FLAGS=--minimal OSXKVM="$own"
"$T" leavekc-a "${base[@]}" FWNAME=BHYVE-uvm-prof OC_LOG= OC_FLAGS="--minimal --leave-kc" OSXKVM="$own"
"$T" min-a "${base[@]}" FWNAME=BHYVE-min
"$T" full-a "${base[@]}" FWNAME=BHYVE
