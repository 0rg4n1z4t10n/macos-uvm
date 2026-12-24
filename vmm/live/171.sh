# 21 short starts with hv_vcpu_run: how often one prints nothing at all (and where the vCPUs are then), and whether the Mac lives through them.
sudo mdutil -a -i off > /dev/null 2>&1
nohup "$GITHUB_WORKSPACE/vmm/ci/memlog.sh" "$PWD/log/mem.txt" > /dev/null 2>&1 &
"$GITHUB_WORKSPACE/vmm/ci/get-bins.sh" || exit 1
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
export BOOT_TIMEOUT=12
for i in $(seq 7); do
  for f in BHYVE-uvm BHYVE-min BHYVE; do "$T" start-$f-$i PID1=1 FB=0 UVM_VMM_TRACE=10 FWNAME=$f 2>&1 | grep -v "^START\|^MARKS"; done
done
