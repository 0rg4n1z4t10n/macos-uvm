# Boot arguments one at a time, three interleaved rounds, on the original collection. serial=0 has no
# serial shell, so compare the vsock column.
cd "$OUT"
K="$GITHUB_WORKSPACE/vmm/kernel"; T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W)
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$K/kc.sh" put vm/uvmrec.cdr kc/apple.kc > /dev/null
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do
  "$T" ref-$v "${base[@]}"
  BOOT_TIMEOUT=50 "$T" serial0-$v "${base[@]}" BOOT_ARGS="serial=0"
  "$T" noiolog-$v "${base[@]}" BOOT_ARGS="serial=0x13"
  "$T" nbuf-$v "${base[@]}" BOOT_ARGS="serial=3 nbuf=1024"
  "$T" x2apic-$v "${base[@]}" VMM_FLAGS="-W -x"
done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
