# 030 with system-id still stops: dump memory again and show the boot thread and any thread waiting in IOKit.
cd "$OUT"
dw=$(find kdk/x -path "*kernel.dSYM/Contents/Resources/DWARF/kernel" | head -1)
dsym=$(find kdk/x -name kernel.dSYM -maxdepth 6 | head -1)
strings -a vm/vmm.err 2>/dev/null | tail -3
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
rm -rf mdump
"$T" kcboot-dump2 PID1=1 FB=0 NET=1 VSOCK=1 MEM=2G VMM_FLAGS=-W BOOT_TIMEOUT=50 KCBOOT=1 UVM_VMM_MEMDUMP=40,"$OUT/mdump"
python3 "$GITHUB_WORKSPACE/vmm/tools/kthreads.py" mdump/mem vm/boot.kc "$dw" offsets.json > kthreads3.txt 2>&1
awk '/^thread/ {n++} n==1' kthreads3.txt | head -30
for a in $(awk '/^thread/ {n++} n==1' kthreads3.txt | grep -o "kdk 0x[0-9a-f]*" | awk '{print $2}' | sort -u); do printf "%s  " "$a"; atos -o "$dsym" -arch x86_64 "$a"; done
grep -A14 "waitForService\|waitQuiet\|IOPlatform" kthreads3.txt | head -60
LC_ALL=C grep -ao "system-id" mdump/mem | head -2
cp kthreads3.txt "${LOGDIR:-log}/kthreads3.txt"
