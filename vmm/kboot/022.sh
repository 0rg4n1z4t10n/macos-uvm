# Who sets up the CPU interrupt controller (and so the processor count) on x86, in this collection.
cd "$OUT"
python3 "$GITHUB_WORKSPACE/vmm/tools/kcsym.py" vm/boot.kc '/CPUInterruptController|initCPUInterrupt|ml_set_max_cpus|registerCPUInterrupt' | head -40
