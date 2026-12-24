# How often a firmware start prints nothing at all (one of the kernel thread's three BHYVE-min boots did): 15 starts each, 12 s at most.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
export BOOT_TIMEOUT=12
for i in $(seq 15); do
  for f in BHYVE-min BHYVE-uvm BHYVE; do "$T" start-$f-$i PID1=1 FB=0 FWNAME=$f 2>&1 | grep -v "^START\|^MARKS"; done
done
