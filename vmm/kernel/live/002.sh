# Where the kernel's time goes: the profiler on Apple's kernel, 4 GB and 3 GB.
cd "$OUT"; . ./kdkroot.txt; mkdir -p prof
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"; P="$GITHUB_WORKSPACE/vmm/tools/kprof.py"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
"$T" plain "${base[@]}"
for m in 4 3; do
  "$T" prof${m}g "${base[@]}" MEM=${m}G UVM_VMM_PROF=$OUT/prof/$m.prof
  "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; sudo chmod a+r prof/$m.prof; ls -la prof/$m.prof
  k=$(awk '/Darwin Kernel Version/ {print $1; exit}' log/serial-prof${m}g.log); s=$(awk '/UVM-SHELL ready/ {print $1; exit}' log/serial-prof${m}g.log)
  python3 "$P" prof/$m.prof --images > log/images-${m}g.txt 2>&1; head -5 log/images-${m}g.txt
  python3 "$P" prof/$m.prof --kdk "$KDKROOT" --t0 @vm/t0 --from "$k" --to "$s" --top 60 > log/prof-${m}g.txt 2>&1
  echo "== ${m}G kernel banner $k, shell $s"; tail -120 log/prof-${m}g.txt
done
