# What a first memory touch, a VM exit and a kick cost here.
cd "$GITHUB_WORKSPACE/vmm/tools" && clang -O2 -o "$OUT/hvbench" hvbench.c -framework Hypervisor && codesign -f -s - --entitlements hv.entitlements "$OUT/hvbench"
cd "$OUT"; sysctl -n machdep.cpu.brand_string hw.ncpu hw.memsize; sw_vers
./hvbench kick
./hvbench -t 20 -m 256 mem
./hvbench -t 20 -n 50000 exit vmcs
