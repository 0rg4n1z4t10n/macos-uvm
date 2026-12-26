"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
./hvstress -H -w 100000 1 vm & sleep 3
FW=$OUT/bins "$GITHUB_WORKSPACE/vmm/hosts/startstop.sh" 60
pkill hvstress
