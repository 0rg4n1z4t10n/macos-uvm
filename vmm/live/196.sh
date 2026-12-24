# The 400 MB test with all memory mapped by the extra vCPUs, and with 2 MB pages if they work, then one boot on the firmware path with the extra vCPUs.
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 BOOT_TIMEOUT=45)
TOUCH=400 "$T" kc-touch-plain "${base[@]}" KCBOOT=1
TOUCH=400 "$T" kc-touch-warm "${base[@]}" KCBOOT=1 UVM_VMM_MEM=warm UVM_VMM_MEM_MB=0
grep -h "warm-up" log/vmm-kc-touch-warm.err
[ -f log/2mb-ok ] && TOUCH=400 "$T" kc-touch-2mb "${base[@]}" KCBOOT=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=2048
"$T" min-warm "${base[@]}" FWNAME=BHYVE-min UVM_VMM_MEM=warm
grep -h "warm-up" log/vmm-min-warm.err
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
