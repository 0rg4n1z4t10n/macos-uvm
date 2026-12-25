# uvm-mem as it goes into the patch (only the memory it holds, no pages of the VMM's own). By the Mac: on a slow one starts with and without it in turns and the
# fixed job, for the goal of 1 s. On another one from VM to VM once more, without uvm-mem, and a few starts in turns. 555 does the other half.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
for i in 1 2 3 4 5 6 7; do speed "alone-$i"; sleep 1; done
ms=$(grep "^HOST alone-" log/rows.txt | sed 's/.*arithmetic \([0-9]*\) ms/\1/' | sort -n | sed -n 4p); [ "$ms" -ge 44 ] && c=slow || c=other
echo $c > class; echo "CLASS $c ($ms ms)" | tee -a log/rows.txt
if [ $c = slow ]; then
  keeper 2048; TURN=s turns 5 new new+kept; job new+kept s8; job new s8; job new s9; job new+kept s9; keeper 0
else
  vm_to_vm; keeper_gone; keeper 1024; TURN=t turns 3 new new+kept; keeper 0
fi
cat log/rows.txt
