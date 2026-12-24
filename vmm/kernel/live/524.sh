# UVM_VMM_READY: our VMM takes 0.17 to 0.19 s before the kernel runs, 0.13 of it copying and changing the same kernel again. ready keeps what comes out in a file, and the
# next start maps it. In 522 every start made the file again, since each has its own copy of the collection; the copies keep their time now.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
try best+ready q0; ls -ls ready-*.kc; TURN=q turns 5 best best+ready
for i in 1 2 3 4 5; do for n in best best+ready; do echo "MARKS $n $i $(sed -n 's/^uvm-vmm: mark *\([0-9]*\) us (+ *\([0-9]*\)) \(started\|arguments\|options\|kernel.*\|hand-over\)$/\3 \2 at \1,/p' "$main/log/vmm-$n-q$i.txt" | tr '\n' ' ')"; done; done
grep -h "ready from\|is kept\|isn't kept" "$main"/log/vmm-best+ready-q*.txt | sort | uniq -c; pages best+ready; cat log/rows.txt
