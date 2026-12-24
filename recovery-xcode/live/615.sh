# What crashed in the last VM; then the boot disk again with OpenCL's files, the iPhone, the UI test, and every service that ran.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 60 "tail -5 /uvm/work/test.log | cut -c1-300; ps axo pid,%cpu,time,command | sort -k2 -rn | head -12 | cut -c1-200; p=\$(pgrep -x xcodebuild | head -1); sample \$p 3 -file /uvm/tmp/sample.txt > /dev/null 2>&1; sync"; ctl get /uvm/work/test.log log/test614.log; ctl get /uvm/tmp/sample.txt log/sample614.txt
g -t 60 "$(cat "$T/../guest/crashes.sh")"; ctl get /uvm/tmp/last.ips log/last614.ips
down; DEMAND=1 "$T/mkmap.sh" all cache jobs files 2>&1 | tail -1 | cut -c1-200
simvm || exit 1
g -t 1300 "WAIT=1200 /usr/local/uvm/simboot.sh" > log/boot615.txt; grep -E "^boot|processor time|OpenCL" -A6 log/boot615.txt | cut -c1-170; ctl get /uvm/tmp/shot.png log/shot615.png
g -t 1500 "/usr/local/uvm/app.sh uitest"; ctl get /uvm/work/uitest.log log/uitest.log; ctl get /uvm/work/test.log log/test.log
g "/usr/local/uvm/census.sh" > log/census615.txt; cat log/census615.txt; g -t 60 /usr/local/uvm/crashes.sh; savelogs 615
