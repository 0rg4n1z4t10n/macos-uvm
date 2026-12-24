# The kit (Apple's signature first), one baseline boot, and what the recovery's kernel collection holds.
set -o pipefail
git config --global http.lowSpeedLimit 500; git config --global http.lowSpeedTime 25
cd "$GITHUB_WORKSPACE" && make -C vmm/hv -j"$(sysctl -n hw.ncpu)" > "$OUT/make.log" 2>&1 || { grep -A3 error "$OUT/make.log" | head -40; exit 1; }
cd "$OUT"
K="$GITHUB_WORKSPACE/vmm/kernel"
sw_vers; sysctl -n machdep.cpu.brand_string hw.memsize hw.ncpu; df -h / | tail -1; xcodebuild -version
"$K/kdk.sh" | tee kdkroot.txt || exit 1
. ./kdkroot.txt; df -h / | tail -1; ls "$KDKROOT/System/Library/Kernels"
sudo mdutil -a -i off > /dev/null 2>&1
"$GITHUB_WORKSPACE/vmm/ci/trial.sh" first REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 SMC=1 VMM_FLAGS=-W
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'kmutil showloaded 2>/dev/null | sed -E "s/ +/ /g" | cut -d" " -f7- ' > log/loaded.txt; wc -l log/loaded.txt
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
mkdir -p kc prof; "$K/kc.sh" get vm/uvmrec.cdr kc/apple.kc
awk '{print $1}' log/loaded.txt | grep '^com\.apple' | grep -v '^com\.apple\.kpi\.' > kc/loaded.txt
python3 "$K/kcset.py" "$KDKROOT" "$K/sets/minimal.txt" --out kc/minimal.txt | tail -1; wc -l kc/*.txt
for w in apple; do python3 "$K/kcplist.py" kc/$w.kc tmpfs BSDKextStarter 2>&1 | cut -c1-2500; done
