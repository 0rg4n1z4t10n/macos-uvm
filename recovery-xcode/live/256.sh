cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$g -t 90 'uptime; sysctl machdep.x2apic_enabled 2>&1; ls -la /uvm/app.sh'
$g -t 10 'rm -rf /uvm/work/dd; (bash /uvm/app.sh device > /tmp/device.txt 2>&1 < /dev/null &) ; echo started'
for i in $(seq 10); do $g -t 30 'echo "$(uptime | sed "s/.*averages://") $(grep -cE "^[A-Z][A-Za-z]+ .*\(in target" /uvm/work/device.log) $(grep -E "^[A-Z][A-Za-z]+ .*\(in target" /uvm/work/device.log | tail -1 | cut -c1-60)"; cat /tmp/device.txt; ps axo %cpu,time,rss,command | sort -nr | head -6 | sed -E "s#/uvm/runtime.*RuntimeRoot#RT#; s#/uvm/xcode/Xcode.app/Contents/Developer#DEV#" | cut -c1-120' | tee last.txt; grep -q "device: rc" last.txt && break; sleep 20; done
