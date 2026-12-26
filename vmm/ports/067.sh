# Every kind of change on the host once more, with attributes that macOS keeps for a second.
[ -x "$OUT/vt/hv/build/uvm-vmm-core" ] && export VMM_CORE=$OUT/vt/hv/build/uvm-vmm-core T_HOLD=1000
for n in 036 037 038; do echo "=== $n"; (. "$GITHUB_WORKSPACE/vmm/ports/$n.sh") 2>&1; done
