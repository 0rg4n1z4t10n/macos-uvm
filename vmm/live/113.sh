# BHYVE.fd against BHYVE-min.fd, both with nothing else changed, three boots each, interleaved; slide=0 on the last ones.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0)
for v in a b c; do
  "$T" full-$v "${base[@]}" FWNAME=BHYVE
  "$T" min-$v "${base[@]}" FWNAME=BHYVE-min
done
for v in a b; do "$T" min-slide0-$v "${base[@]}" FWNAME=BHYVE-min BOOT_ARGS="serial=3 slide=0"; done
