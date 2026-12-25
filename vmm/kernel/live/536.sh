# With blocks the first start lost its Mac (536-lost2.log): hv_vm_map refused the first one, and the VMM ended itself with its processors made.
# Which memory does hv_vm_map take? No processor and no guest here.
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvmap "$T/hvmap.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvmap || exit 1
./hvmap; echo "exit $?"
