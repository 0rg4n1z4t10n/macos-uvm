# The kit (Apple's signature first), one baseline boot, and what the recovery's kernel collection holds.
set -o pipefail
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -A3 error "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
K="$GITHUB_WORKSPACE/vmm/kernel"
sw_vers; sysctl -n machdep.cpu.brand_string hw.memsize hw.ncpu; df -h / | tail -1; xcodebuild -version
"$K/kdk.sh" | tee kdkroot.txt || exit 1
. ./kdkroot.txt; df -h / | tail -1; ls "$KDKROOT/System/Library/Kernels"
h=$(find "$(xcrun --show-sdk-path)/System/Library/Frameworks/Hypervisor.framework" -name 'hv_vcpu*.h' -o -name 'hv.h' | sort -u); grep -n -B22 "hv_vcpu_run_until" $h | head -70
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
"$GITHUB_WORKSPACE/vmm/ci/trial.sh" first REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'kmutil showloaded 2>/dev/null | sed -E "s/ +/ /g" | cut -d" " -f7- ' > log/loaded.txt; wc -l log/loaded.txt
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'sw_vers; ls /System/Library/Extensions | wc -l; ls /System/Library/Extensions/apfs.kext/Contents/MacOS 2>&1'
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
mkdir -p kc; "$K/kc.sh" get vm/uvmrec.cdr kc/apple.kc
python3 "$K/kcinfo.py" kc/apple.kc --kdk "$KDKROOT" --names > log/apple-kc.txt; head -20 log/apple-kc.txt; tail -1 log/apple-kc.txt
kmutil create --help > log/kmutil-help.txt 2>&1
python3 "$K/kcset.py" "$KDKROOT" "$K/sets/minimal.txt" --out kc/minimal.txt
