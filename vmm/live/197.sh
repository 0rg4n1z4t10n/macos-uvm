# Which starting states of a vCPU does Hypervisor.framework accept? The warm-up's 64-bit one fails with HV_ERROR.
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
t=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o entrytest "$t/entrytest.c" -framework Hypervisor && codesign -f -s - --entitlements "$t/hv.entitlements" entrytest || exit 1
./entrytest; echo "status $?"
