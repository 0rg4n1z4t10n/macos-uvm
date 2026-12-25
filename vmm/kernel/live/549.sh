# Does the test of uvm-mem's clearing find memory that wasn't cleared, and none otherwise? Then, by the Mac: on a slow one starts and the fixed job in
# turns, for the goal of 1 s; on another one what is left of a start (slide, leaves) and why the change to the first time doesn't fit Apple's kernel.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
for i in 1 2 3 4 5 6 7; do speed "alone-$i"; sleep 1; done
ms=$(grep "^HOST alone-" log/rows.txt | sed 's/.*arithmetic \([0-9]*\) ms/\1/' | sort -n | sed -n 4p); echo "CLASS $([ "$ms" -ge 44 ] && echo slow || echo "not slow") ($ms ms)" | tee -a log/rows.txt
kept_proof
if [ "$ms" -ge 44 ]; then
  keeper 2048; TURN=s turns 5 new new+kept; job new+kept s8; job new s8; job new s9; job new+kept s9
else
  python3 "$W/vmm/tools/calls.py" kit/boot.kc _clock_initialize_calendar _PEGetUTCTimeOfDay _IOKitInitializeTime
  keeper 2048; TURN=h turns 5 new+kept new+kept+slide+leaves; KIND=prof try new+kept+slide+leaves p
fi
keeper 0; grep -h "slide of\|the kernel asks\|the kernel gets\|all threads" "$main"/log/vmm-new+kept*.txt | sort | uniq -c; cat log/rows.txt
