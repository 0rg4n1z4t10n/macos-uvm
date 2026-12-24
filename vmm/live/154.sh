# BHYVE-min.fd without the memory fill (the kernel thread's run compared it with BHYVE.fd): with a random kernel address and with slide=0.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0)
for v in a b c; do
  "$T" nofill-$v "${base[@]}" FWNAME=BHYVE-min
  "$T" slide0-$v "${base[@]}" FWNAME=BHYVE-min BOOT_ARGS="serial=3 slide=0"
done
