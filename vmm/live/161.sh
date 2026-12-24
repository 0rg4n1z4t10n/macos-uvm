# The new firmware and the smaller OpenCore, then BHYVE-min for comparison; plain guest memory throughout.
sudo mdutil -a -i off > /dev/null 2>&1
nohup "$GITHUB_WORKSPACE/vmm/ci/memlog.sh" "$PWD/log/mem.txt" > /dev/null 2>&1 &
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
own=$OUT/bins/oc
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 UVM_VMM_RUN_UNTIL=1)
"$T" min-a REBUILD=1 "${base[@]}" FWNAME=BHYVE-min
"$T" uvm-a "${base[@]}" FWNAME=BHYVE-uvm-prof
"$T" uvm-minimal-a "${base[@]}" FWNAME=BHYVE-uvm-prof OC_LOG= OC_FLAGS=--minimal
"$T" uvm-ownoc-a "${base[@]}" FWNAME=BHYVE-uvm-prof OC_LOG= OC_FLAGS=--minimal OSXKVM="$own"
"$T" leavekc-a "${base[@]}" FWNAME=BHYVE-uvm-prof OC_LOG= OC_FLAGS="--minimal --leave-kc" OSXKVM="$own"
