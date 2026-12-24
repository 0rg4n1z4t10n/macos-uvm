# What an exit and a VMCS access cost (no memory rows: a loop of first touches took this runner's kind down twice).
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
cd "$GITHUB_WORKSPACE/vmm/tools" && clang -O2 -o "$OUT/hvbench" hvbench.c -framework Hypervisor && codesign -f -s - --entitlements hv.entitlements "$OUT/hvbench"
cd "$OUT"; ./hvbench -t 20 -n 20000 exit vmcs
