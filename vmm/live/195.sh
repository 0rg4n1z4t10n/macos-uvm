# Direct kernel boot, round d: plain, then with extra vCPUs that map the guest's memory.
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45)
"$T" kc-plain-d "${base[@]}"
"$T" kc-warm-d "${base[@]}" UVM_VMM_MEM=warm
grep -h "warm-up" log/vmm-kc-warm-d.err
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
