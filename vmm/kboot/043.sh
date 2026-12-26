# Direct boot vs firmware path, same session, five boots each in alternating order, no debug prints.
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
for i in 1 2 3 4 5; do
  if [ $((i % 2)) = 1 ]; then
    "$T" kc-$i PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1 | grep ROW
    "$T" fw-$i PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=90 | grep ROW
  else
    "$T" fw-$i PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=90 | grep ROW
    "$T" kc-$i PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=60 KCBOOT=1 | grep ROW
  fi
done
