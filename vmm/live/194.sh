# Direct kernel boot without and with extra vCPUs that map the guest's memory (UVM_VMM_MEM=warm), pair d of four. One script per pair, so a lost Mac costs one pair.
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45)
"$T" kc-plain-d "${base[@]}"
"$T" kc-warm-d "${base[@]}" UVM_VMM_MEM=warm
grep -h "warm-up" log/vmm-kc-warm-d.err
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
