# Memory: how its size and the way the host backs it change the boot. "fast" is the firmware thread's uvm-vmm-core
# (branch claude/fast-firmware-d8azl1).
cd "$OUT"; . "$GITHUB_WORKSPACE/vmm/kernel/rounds.sh"; use_kc apple; export BOOT_TIMEOUT=100
git clone -q --depth 1 -b claude/fast-firmware-d8azl1 "https://github.com/$GITHUB_REPOSITORY" fast && git -C fast log -1 --oneline
make -C fast/vmm/hv -j"$(sysctl -n hw.ncpu)" build/uvm-vmm-core > fast.log 2>&1 || grep -A3 error fast.log | head -20
variant() {
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; unset VMM_CORE
  case $1 in
    3g) opts=(MEM=3G) ;;
    2g) opts=(MEM=2G) ;;
    delay3) opts=(BOOT_ARGS="serial=3 delay_above_gb=3") ;;
    fast) export VMM_CORE=$OUT/fast/vmm/hv/build/uvm-vmm-core; opts=(UVM_VMM_RUN_UNTIL=1) ;;
    fast2m) export VMM_CORE=$OUT/fast/vmm/hv/build/uvm-vmm-core; opts=(UVM_VMM_RUN_UNTIL=1 UVM_VMM_MEM=superpage UVM_VMM_MEM_MB=2048) ;;
  esac
}
rounds 4g 3g 2g delay3 fast fast2m
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
