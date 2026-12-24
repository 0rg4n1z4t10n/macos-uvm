#now
cd "$OUT"; g=$GITHUB_WORKSPACE/recovery-xcode/tools/gsh.py
for i in 1 2 3 4; do $g -t 40 'date; uptime; tail -4 /tmp/bs3.txt | cut -c1-90; grep -cE "^[A-Z][A-Za-z]+ .*\(in target" /uvm/work/device.log; tail -2 /uvm/work/device.log | cut -c1-160; ps ax | grep -c "[x]codebuild -proj"'; sleep 25; done
