# 027: the boot thread sleeps inside OSRuntimeCallStructorsInSection, called from removeKextBootstrap
# (the __KLDDATA destructors), on an event on its own stack. Name every return address on its stack with
# file and line from the KDK's dSYM, from the same memory dump.
cd "$OUT"
dw=$(find kdk/x -path "*kernel.dSYM/Contents/Resources/DWARF/kernel" | head -1)
dsym=$(find kdk/x -name kernel.dSYM -maxdepth 6 | head -1)
python3 "$GITHUB_WORKSPACE/vmm/tools/kthreads.py" mdump/mem vm/boot.kc "$dw" offsets.json -scan > kthreads2.txt 2>&1
awk '/^thread/ {n++} n==1' kthreads2.txt | head -80
addrs=$(awk '/^thread/ {n++} n==1' kthreads2.txt | grep -o "kdk 0x[0-9a-f]*" | awk '{print $2}' | sort -u)
for a in $addrs; do printf "%s  " "$a"; atos -o "$dsym" -arch x86_64 "$a"; done
python3 "$GITHUB_WORKSPACE/vmm/tools/kdkaddr.py" "$dw" vm/boot.kc _sKextLock __ZL9sKextLock 2>/dev/null
cp kthreads2.txt "${LOGDIR:-log}/kthreads2.txt"
