echo "HOST $(sw_vers -productVersion), booted $(sysctl -n kern.boottime | sed 's/.*} //')"
cd "$GITHUB_WORKSPACE/vmm/tools" && clang -O2 -o "$OUT/hvstress" hvstress.c -framework Hypervisor && codesign -f -s - --entitlements hv.entitlements "$OUT/hvstress"
cd "$OUT"; ./hvstress 200 vm map vcpu run touch kick smp
