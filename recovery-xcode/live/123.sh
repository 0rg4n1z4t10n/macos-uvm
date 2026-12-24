#now
cd "$OUT"; tail -25 vm/serial.log | cut -c1-180; tail -3 vm/vmm.err; pgrep -fl uvm-vmm-core | cut -c1-60; date
