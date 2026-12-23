#now
cd "$OUT"; ps axo pid,etime,stat,command | grep -E "uvm-vmm|cmd-10|vm.sh|vmsh|ditto|hdiutil" | grep -v grep | cut -c1-200; tail -5 vm/vmm.err; tail -5 vm/serial.log; df -m xcode.dmg | tail -1; df -m /tmp/uvm-xcode | tail -1
sudo pkill -QUIT -f hv/build/uvm-vmm-core; sleep 2; pkill -f cmd-102.sh; pkill -f "vm.sh wait"
