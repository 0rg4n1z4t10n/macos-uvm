#now
pkill -f cmd-231.sh; pkill -f get.sh; pkill -f vmsh.py; pkill -f "Python -"; cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; g=$R/tools/gsh.py
for i in $(seq 10); do "$VMM/ci/vmsh.py" --put $R/guest/tcpd.pl /tmp/tcpd.pl && break; done
"$VMM/ci/vmsh.py" -t 10 '(perl /tmp/tcpd.pl < /dev/null > /dev/null 2>&1 &); sleep 1; echo started'
$g -t 30 'uptime; sysctl kern.memorystatus_level; ps axo pid,ppid,stat,%cpu,time,rss,command | sort -k4 -nr | head -20 | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#" | cut -c1-130; ls -la /uvm/tmp'
$g -t 30 -o log/shot3.png 'cat /uvm/tmp/shot.png'; ls -la log/shot3.png
