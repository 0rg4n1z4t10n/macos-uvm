# How often a start prints nothing at all (seen once with BHYVE-min in the kernel thread's run and once with BHYVE in guest-init's), and where the vCPUs are then.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
export BOOT_TIMEOUT=12
for i in $(seq 15); do
  for f in BHYVE-min BHYVE-uvm BHYVE; do "$T" start-$f-$i PID1=1 FB=0 UVM_VMM_TRACE=10 FWNAME=$f 2>&1 | grep -v "^START\|^MARKS"; done
done
