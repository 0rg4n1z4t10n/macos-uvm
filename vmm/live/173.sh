# hv_vcpu_run_until on purpose, many short starts: does it lose the Mac, or stop sooner than the 30 starts of 172 did?
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
export BOOT_TIMEOUT=12
for i in $(seq 20); do "$T" until-$i PID1=1 FB=0 UVM_VMM_RUN_UNTIL=1 FWNAME=BHYVE-uvm 2>&1 | grep -v "^START\|^MARKS"; done
