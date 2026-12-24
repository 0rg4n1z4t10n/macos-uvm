# Direct kernel boot, round b of four: plain, extra vCPUs that map the guest's memory, and 2 MB pages if script 192 found them safe.
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45)
"$T" kc-plain-b "${base[@]}"
"$T" kc-warm-b "${base[@]}" UVM_VMM_MEM=warm
grep -h "warm-up" log/vmm-kc-warm-b.err
[ -f log/2mb-ok ] && { "$T" kc-2mb-b "${base[@]}" UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=1024; grep -h "2 MB pages" log/vmm-kc-2mb-b.err; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
