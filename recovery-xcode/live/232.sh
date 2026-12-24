#now
cd "$OUT"; date; tail -3 vm/serial.log | cut -c1-150; ps axo pid,etime,command | grep -E "vmsh|get.sh|python3 -" | grep -v grep | cut -c1-150; ls -la log | tail -4; grep -a "UVM-END\|UVM-BEGIN" vm/serial.log | tail -4
