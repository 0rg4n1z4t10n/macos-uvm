#now
cd "$OUT"; date; df -m /tmp/uvm-xcode | tail -1; ls /tmp/uvm-xcode/Xcode.app/Contents/Developer/Platforms; iostat -w 3 -c 3 disk0; ps axo pid,etime,%cpu,command | sort -k3 -nr | head -8 | cut -c1-130; sleep 20; df -m /tmp/uvm-xcode | tail -1; uptime
