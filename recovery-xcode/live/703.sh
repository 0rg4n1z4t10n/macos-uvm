# The newest VMM: a new VM, the app built for the Simulator, the iPhone's first start in a VM, unit tests, UI test.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || { savelogs 703; exit 1; }
g -t 1200 "/usr/local/uvm/app.sh sim"
g -t 1000 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot703.txt; grep -E "^boot|where the time" -A22 log/boot703.txt | grep -v "^PNG\|Detected" | cut -c1-170; ctl get /uvm/tmp/shot.png log/shot703.png
g -t 900 "/usr/local/uvm/app.sh test"
g -t 900 "/usr/local/uvm/app.sh uitest"; ctl get /uvm/work/uitest.log log/uitest703.log
g "/usr/local/uvm/census.sh" > log/census703.txt; savelogs 703
