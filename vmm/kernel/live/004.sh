# 001 and 002 again: their first boot failed on a missing folder.
cd "$OUT"; . ./kdkroot.txt; K="$GITHUB_WORKSPACE/vmm/kernel"
"$GITHUB_WORKSPACE/vmm/ci/trial.sh" first REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'kmutil showloaded 2>/dev/null | sed -E "s/ +/ /g" | cut -d" " -f7- ' > log/loaded.txt; wc -l log/loaded.txt
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'sw_vers; ls /System/Library/Extensions | wc -l; ls /System/Library/Extensions/apfs.kext/Contents/MacOS 2>&1'
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
mkdir -p kc; "$K/kc.sh" get vm/uvmrec.cdr kc/apple.kc
python3 "$K/kcinfo.py" kc/apple.kc --kdk "$KDKROOT" --names > log/apple-kc.txt; head -20 log/apple-kc.txt; tail -1 log/apple-kc.txt
python3 "$K/kcset.py" "$KDKROOT" "$K/sets/minimal.txt" --out kc/minimal.txt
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
