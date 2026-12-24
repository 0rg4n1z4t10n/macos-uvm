# How often a start prints nothing at all, and where the vCPUs are then: 10 starts per firmware, 12 s at most.
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
export BOOT_TIMEOUT=12
for i in $(seq 10); do
  for f in BHYVE-min BHYVE-uvm BHYVE; do "$T" start-$f-$i PID1=1 FB=0 UVM_VMM_TRACE=10 FWNAME=$f 2>&1 | grep -v "^START\|^MARKS"; done
done
