# kcboot stops after "lockdown mode in nvram is off": where are the vCPUs?
cd "$OUT"
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W BOOT_TIMEOUT=45 UVM_VMM_TRACE=15)
"$T" kcboot-b "${base[@]}" KCBOOT=1
tail -3 vm/serial.log | cut -c1-150
grep -a -v "^$" vm/vmm.err | tail -45 | cut -c1-220
rips=$(grep -a -o "rip[= ]*0x[0-9a-f]*" vm/vmm.err | tail -8 | grep -o "0x[0-9a-f]*" | sort -u)
python3 "$GITHUB_WORKSPACE/vmm/tools/kcsym.py" vm/boot.kc $rips
