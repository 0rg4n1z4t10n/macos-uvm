cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
for i in 1 2 3 4 5 6; do vmsh -t 20 'uptime; tail -4 /tmp/bs.txt | head -3; cat /tmp/shot.txt; ps axo pid,%cpu,time,rss,command | sort -k2 -nr | head -12 | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#" | cut -c1-130'; sleep 20; done
grep -a "UVM-O" -v vm/serial.log | tail -30 | cut -c1-220
