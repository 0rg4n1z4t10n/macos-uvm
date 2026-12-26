# kcboot stops inside OSKextRemoveKextBootstrap (023, 025), not for memory (024), and keepsyms=1 doesn't
# help (026). Dump guest memory while it idles and list every kernel thread with its wait event and
# backtrace, to see what the boot thread waits on. KDK: Dortania's copy, Apple's signature checked first;
# nothing from it leaves the runner.
cd "$OUT"
mkdir -p kdk && cd kdk
[ -f kdk.dmg ] || curl -sSL --retry 3 -o kdk.dmg https://github.com/dortania/KdkSupportPkg/releases/download/24H241/Kernel_Debug_Kit_15.8.3_build_24H241.dmg
mnt=$(hdiutil attach -nobrowse -readonly kdk.dmg | awk -F'\t' 'END {print $NF}')
pkg=$(ls "$mnt"/*.pkg | head -1)
pkgutil --check-signature "$pkg" | head -2
if ! pkgutil --check-signature "$pkg" | grep -q "Status: signed Apple Software"; then
  echo "not signed by Apple: stopping"; hdiutil detach "$mnt" >/dev/null; exit 1
fi
[ -d x ] || pkgutil --expand-full "$pkg" x > /dev/null
hdiutil detach "$mnt" > /dev/null
cd "$OUT"
k=$(find kdk/x -path "*System/Library/Kernels/kernel" -type f | head -1)
dw=$(find kdk/x -path "*kernel.dSYM/Contents/Resources/DWARF/kernel" | head -1)
PYTHONPATH=$(lldb -P) xcrun python3 "$GITHUB_WORKSPACE/vmm/tools/kdkoffsets.py" "$k" | tee offsets.json
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
rm -rf "$OUT/mdump"
"$T" kcboot-dump REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 MEM=2G VMM_FLAGS=-W BOOT_TIMEOUT=50 KCBOOT=1 UVM_VMM_MEMDUMP=40,"$OUT/mdump"
ls -la mdump; grep -a "uvm-kboot" vm/vmm.err | tail -2
python3 "$GITHUB_WORKSPACE/vmm/tools/kthreads.py" mdump/mem vm/boot.kc "$dw" offsets.json > kthreads.txt 2>&1
grep -c "^thread" kthreads.txt; head -5 kthreads.txt
grep -B1 -A24 -iE "OSKext|removeKextBootstrap|ml_static_mfree|kernel_bootstrap_thread" kthreads.txt | head -120
cp kthreads.txt "${LOGDIR:-log}/kthreads.txt"
