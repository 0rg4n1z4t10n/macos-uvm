"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
for stop in tidy exit; do FW=$OUT/bins UVM_VMM_STOP=$stop "$GITHUB_WORKSPACE/vmm/hosts/startstop.sh" 60; done
