#now
cd "$OUT"; tail -25 vm/serial.log | cut -c1-180; tail -3 vm/vmm.err; ps axo pid,etime,%cpu,stat,command | grep -E "uvm-vmm-core|vm.sh|vmsh" | grep -v grep | cut -c1-120; date; ifconfig bridge100 | grep inet
