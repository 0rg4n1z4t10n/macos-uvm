# Direct kernel boot, round a: plain, then with extra vCPUs that map the guest's memory.
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 KCBOOT=1 BOOT_TIMEOUT=45)
"$T" kc-plain-a "${base[@]}"
"$T" kc-warm-a "${base[@]}" UVM_VMM_MEM=warm
grep -h "warm-up" log/vmm-kc-warm-a.err
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
