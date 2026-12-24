"$GITHUB_WORKSPACE/vmm/hosts/whoami.sh"
cd "$GITHUB_WORKSPACE/vmm/tools" && clang -O2 -o "$OUT/hvstress" hvstress.c -framework Hypervisor && codesign -f -s - --entitlements hv.entitlements "$OUT/hvstress"
cd "$OUT"; ./hvstress 200 vm map vcpu run touch kick smp
