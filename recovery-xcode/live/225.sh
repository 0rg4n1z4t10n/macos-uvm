#now
pkill -f cmd-224.sh; pkill -f vmsh.py
cd "$OUT"; date; for i in 1 2 3; do tail -1 vm/serial.log | cut -c1-160; ps axo %cpu,time,rss,command | grep uvm-vmm-core | grep -v "sudo\|grep" | cut -c1-40; sleep 4; done; grep -a "UVM-" vm/serial.log | tail -5 | cut -c1-200
grep -av "coreaudio\|Audio\|trim'ing" vm/serial.log | tail -25 | cut -c1-220; top -l 1 -n 5 -o cpu | tail -6 | cut -c1-80; vm_stat | head -4
