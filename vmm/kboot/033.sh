# kcboot with an empty NVRAM still stops (032). Add QueryVariableInfo, dump memory, and look at who
# would register the NVRAM controller.
cd "$OUT"
python3 "$GITHUB_WORKSPACE/vmm/tools/kcsym.py" vm/boot.kc '/registerNVRAMController|EFINVRAM.*start|AppleEFIRuntime.*start|publishPlatformUUID' | head -20
dw=$(find kdk/x -path "*kernel.dSYM/Contents/Resources/DWARF/kernel" | head -1)
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
sudo rm -rf mdump
"$T" kcboot-nvram2 REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 MEM=2G VMM_FLAGS=-W BOOT_TIMEOUT=50 KCBOOT=1 UVM_VMM_MEMDUMP=40,"$OUT/mdump"
s="${LOGDIR:-log}/serial-kcboot-nvram2.log"
grep -anE "Copyright|BSD root|panic|EFI|NVRAM" "$s" | head
python3 "$GITHUB_WORKSPACE/vmm/tools/kthreads.py" mdump/mem vm/boot.kc "$dw" offsets.json > kthreads4.txt 2>&1
grep -B3 -A12 -iE "EFI|NVRAM|waitForService" kthreads4.txt | grep -v "^--$" | head -80
cp kthreads4.txt "${LOGDIR:-log}/kthreads4.txt"
