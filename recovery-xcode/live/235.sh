#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; g=$R/tools/gsh.py
$g -t 90 -o log/shot3.png 'cat /uvm/tmp/shot.png'; ls -la log/shot3.png
$g -t 60 'uptime; sysctl kern.memorystatus_level; ps axo pid,ppid,stat,%cpu,time,rss,command | sort -k4 -nr | head -20 | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#" | cut -c1-130; ls -la /uvm/tmp'
