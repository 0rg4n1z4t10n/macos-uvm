# The guest's local APIC again: MMIO registers against x2APIC with the TSC-deadline timer. Three rounds, then a profile.
cd "$OUT"; . ./kdkroot.txt; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; "$GITHUB_WORKSPACE/vmm/kernel/kc.sh" put vm/uvmrec.cdr kc/apple.kc > /dev/null
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"; P="$GITHUB_WORKSPACE/vmm/tools/kprof.py"
base=(PID1=1 FB=0 NET=1 VSOCK=1 SMC=1)
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
for v in a b c; do
  "$T" mmio-$v "${base[@]}" VMM_FLAGS="-W"
  "$T" x2dl-$v "${base[@]}" VMM_FLAGS="-W -x" UVM_VMM_TSC_DEADLINE=1
done 2>&1 | grep --line-buffered -v "Terminated\|sleep 0.05\|vsock.py\|^done"
"$T" x2dl-prof "${base[@]}" VMM_FLAGS="-W -x" UVM_VMM_TSC_DEADLINE=1 UVM_VMM_PROF=$OUT/prof/x2dl.prof
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; sudo chmod a+r prof/x2dl.prof
k=$(awk '/Darwin Kernel Version/ {print $1; exit}' log/serial-x2dl-prof.log); s=$(awk '/UVM-SHELL ready/ {print $1; exit}' log/serial-x2dl-prof.log)
cp vm/t0 prof/x2dl.t0
python3 "$P" prof/x2dl.prof --kdk "$KDKROOT" --t0 @vm/t0 --from "$k" --to "$s" --top 60 > log/prof-x2dl.txt 2>&1
sed -n '/^== .*all vCPUs/,/^-- total/p' log/prof-x2dl.txt | head -30; sed -n '/^-- exits by reason/,$p' log/prof-x2dl.txt | head -30
