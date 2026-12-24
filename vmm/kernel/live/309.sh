# The firmware thread's VMM with 2 MB pages: last but for the APIC trials, since a runner went silent when it started.
cd "$OUT"; . "$GITHUB_WORKSPACE/vmm/kernel/rounds.sh"; use_kc apple; export BOOT_TIMEOUT=100
export VMM_CORE=$OUT/fast/vmm/hv/build/uvm-vmm-core
variant() { [ "$1" = fast ] && opts=(UVM_VMM_RUN_UNTIL=1) || opts=(UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=2048); }
rounds fast fast2m
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
