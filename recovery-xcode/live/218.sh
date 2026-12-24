#now
cd "$OUT"; tail -12 vm/serial.log | cut -c1-200; grep -a "nfs" vm/serial.log | tail -5 | cut -c1-200
nfsstat -s | sed -n 4p; sleep 4; nfsstat -s | sed -n 4p
"$VMM/ci/vmsh.py" -t 25 'uptime; tail -5 /tmp/bs.txt; cat /tmp/shot.txt'
