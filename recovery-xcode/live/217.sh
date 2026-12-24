#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 25 'uptime; tail -5 /tmp/bs.txt; cat /tmp/shot.txt; ls -la /uvm/tmp; ps axo pid,ppid,stat,%cpu,time,rss,command | grep -vE "RuntimeRoot" | sort -k4 -nr | head -16 | cut -c1-170; ps axo pid,ppid,stat,time,command | grep -iE "xcodebuild|xcrun|simctl" | grep -v grep | cut -c1-200'
nfsstat -s | sed -n 3,5p; sleep 3;  nfsstat -s | sed -n 5p; iostat -c 2 -w 2 disk0 | tail -1
