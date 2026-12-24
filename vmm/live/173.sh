# What one exit costs, how several vCPUs map memory together, then boots with extra vCPUs doing that during the boot (UVM_VMM_MEM=warm).
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
t=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvbench "$t/hvbench.c" -framework Hypervisor && codesign -f -s - --entitlements "$t/hv.entitlements" hvbench || exit 1
./hvbench -t 40 -n 20000 -r run exit; ./hvbench -t 40 -m 128 -r run par
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > log/make.txt 2>&1 || { grep -A3 error log/make.txt | head -40; exit 1; }
T="$GITHUB_WORKSPACE/vmm/ci/fwtrial.sh"
base=(PID1=1 FB=0 FWNAME=BHYVE-uvm-prof OC_LOG= OC_FLAGS=--minimal)
for v in a b; do
  "$T" plain-$v "${base[@]}"
  "$T" warm-$v "${base[@]}" UVM_VMM_MEM=warm
  grep -h "warm-up" log/vmm-warm-$v.err
done
TOUCH=400 "$T" warm-touch "${base[@]}" UVM_VMM_MEM=warm UVM_VMM_MEM_MB=0
grep -h "warm-up" log/vmm-warm-touch.err
