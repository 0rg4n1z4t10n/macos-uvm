# Direct kernel boot, round c of four: plain, extra vCPUs that map the guest's memory, and 2 MB pages if script 192 found them safe.
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45)
"$T" kc-plain-c "${base[@]}"
"$T" kc-warm-c "${base[@]}" UVM_VMM_MEM=warm
grep -h "warm-up" log/vmm-kc-warm-c.err
[ -f log/2mb-ok ] && { "$T" kc-2mb-c "${base[@]}" UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=1024; grep -h "2 MB pages" log/vmm-kc-2mb-c.err; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
