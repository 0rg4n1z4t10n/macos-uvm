# Processor count.
cd "$OUT"; . "$GITHUB_WORKSPACE/vmm/kernel/rounds.sh"; use_kc apple; export BOOT_TIMEOUT=100
variant() { opts=(CPUS=${1#cpu}); }
rounds cpu4 cpu2 cpu1
