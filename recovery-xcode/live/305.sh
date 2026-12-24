#now
cd "$OUT"; date; ls -la *.raw *.dmg; cat runtime.txt devicelog.txt 2>/dev/null | tail; df -h /private/tmp/uvm-xcode | tail -1; iostat -w 3 -c 3 disk0; ps axo pid,etime,%cpu,command | sort -k3 -nr | head -8 | cut -c1-120
