#now
for _ in $(seq 60); do pgrep -f 'uvm-vmm-core.*work.dmg' > /dev/null && break; sleep 10; done; sleep 200
# Is the Mac itself short of memory while the VM runs? Its swap, page-outs and who uses its processors and memory.
sysctl vm.swapusage hw.memsize; vm_stat | grep -E "free|active|wired|compress|Swap|Page(ins|outs)|File-backed"; top -l 2 -n 8 -s 5 -o cpu -stats pid,command,cpu,mem,cmprs,state | tail -20
vm_stat 5 6 | tail -6; uptime
