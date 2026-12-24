#now
cd "$OUT"; g=$GITHUB_WORKSPACE/recovery-xcode/tools/gsh.py
$g -t 50 'date; uptime; tail -4 /tmp/bs3.txt; ls -la /uvm/work; grep -cE "^[A-Z][A-Za-z]+ .*\(in target" /uvm/work/device.log; tail -c 1500 /uvm/work/device.log | cut -c1-240; ps axo %cpu,time,rss,command | sort -nr | head -9 | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#; s#/uvm/xcode/Xcode.app/Contents/Developer#DEV#" | cut -c1-150; ps ax | grep -c "[x]codebuild -proj"'
