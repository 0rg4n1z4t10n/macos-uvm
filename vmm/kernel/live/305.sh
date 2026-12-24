# The direct boot without prints, three rounds: recovery's own collection, Apple's kernel with the same drivers from the kit,
# Apple's kernel with the drivers this VM loads, then ours with those.
cd "$OUT"; . ./kdkroot.txt; export KDKROOT BOOT_TIMEOUT=60; . "$GITHUB_WORKSPACE/vmm/kernel/rounds.sh"
"$K/mkkc.sh" "$KDKROOT/System/Library/Kernels/kernel" kc/full.txt kc/afull.kc > log/mkkc-afull.txt 2>&1; cp kc/boot-uuid vm/boot-uuid
base=(PID1=1 FB=0 NET=1 VSOCK=1 KCBOOT=1 VMM_FLAGS=-W)
variant() { "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; cp "kc/${1#d-}.kc" vm/boot.kc || exit 1; }
rounds d-loaded d-apple d-afull d-own-loaded d-serial-loaded
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; rm -f vm/boot.kc vm/boot-uuid
