#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
for i in $(seq 12); do vmsh -t 20 'uptime | sed "s/.*averages//"; tail -5 /tmp/bs.txt | grep -v "^$" | tail -3; cat /tmp/shot.txt 2>/dev/null && ls -la /uvm/tmp' | tee last.txt; grep -q shot.png last.txt && break; sleep 20; done
