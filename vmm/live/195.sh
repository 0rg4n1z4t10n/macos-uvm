# What one exit costs and how several vCPUs map memory together, then the 400 MB test with all memory mapped by the extra vCPUs, and one pair on the firmware path.
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
./hvbench -t 40 -n 20000 -r run exit; ./hvbench -t 40 -m 128 -r run par
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 BOOT_TIMEOUT=45)
TOUCH=400 "$T" kc-touch-plain "${base[@]}" KCBOOT=1
TOUCH=400 "$T" kc-touch-warm "${base[@]}" KCBOOT=1 UVM_VMM_MEM=warm UVM_VMM_MEM_MB=0
grep -h "warm-up" log/vmm-kc-touch-warm.err
"$T" min-warm "${base[@]}" FWNAME=BHYVE-min UVM_VMM_MEM=warm
grep -h "warm-up" log/vmm-min-warm.err
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
