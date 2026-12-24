# BHYVE.fd against BHYVE-min.fd as it was and without the memory fill, nothing else changed, three boots each, interleaved; slide=0 on the last ones.
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
perl -e 'alarm 60; exec @ARGV' git clone -q --depth 1 -b vmm-logs/bins-6aff028ac626-49c0777b81f8 "https://github.com/$GITHUB_REPOSITORY" "$OUT/oldbins"
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0)
for v in a b c; do
  "$T" full-$v "${base[@]}" FWNAME=BHYVE
  "$T" min-$v "${base[@]}" FWNAME=BHYVE-min FW="$OUT/oldbins"
  "$T" nofill-$v "${base[@]}" FWNAME=BHYVE-min
done
for v in a b; do "$T" slide0-$v "${base[@]}" FWNAME=BHYVE-min BOOT_ARGS="serial=3 slide=0"; done
