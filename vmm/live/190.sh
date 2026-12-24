# Setup, repeated when the session goes on on another Mac: quiet the Mac, build the VMM and hvbench, fetch the firmware.
sudo mdutil -a -i off > /dev/null 2>&1
nohup "$GITHUB_WORKSPACE/vmm/ci/memlog.sh" "$PWD/log/mem.txt" > /dev/null 2>&1 &
t=$GITHUB_WORKSPACE/vmm/tools
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
clang -O2 -o hvbench "$t/hvbench.c" -framework Hypervisor && codesign -f -s - --entitlements "$t/hv.entitlements" hvbench || exit 1
clang -O2 -o superalloc "$t/superalloc.c" || exit 1
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
