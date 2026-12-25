# By the Mac: on a slow one starts with and without uvm-mem in turns and the fixed job, for the goal of 1 s. On another one the kernel's first time from
# us (new+kept) against the clock's driver (ask), and with two small cuts on top (trim: no walk over the kexts' headers, no search for Apple's hypervisor).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
for i in 1 2 3 4 5 6 7; do speed "alone-$i"; sleep 1; done
ms=$(grep "^HOST alone-" log/rows.txt | sed 's/.*arithmetic \([0-9]*\) ms/\1/' | sort -n | sed -n 4p); echo "CLASS $([ "$ms" -ge 44 ] && echo slow || echo "not slow") ($ms ms)" | tee -a log/rows.txt
keeper 2048
if [ "$ms" -ge 44 ]; then
  TURN=s turns 5 new new+kept; job new+kept s8; job new s8; job new s9; job new+kept s9; KIND=prof try new+kept p
else
  KIND=prof try new+kept p; TURN=i turns 5 new+kept new+kept+ask new+kept+trim
fi
keeper 0; grep -h "slide of\|the kernel asks\|the kernel gets\|all threads" "$main"/log/vmm-new+kept*.txt | sort | uniq -c; cat log/rows.txt
