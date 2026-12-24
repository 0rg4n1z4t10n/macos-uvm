# The iPhone starts in the VM, then the app's unit tests.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
WAIT=1200; g -t 1400 "WAIT=$WAIT /usr/local/uvm/simboot.sh"; ctl get /uvm/tmp/shot.png log/shot505.png
g -t 1800 "/usr/local/uvm/app.sh test"; g "uptime; /usr/local/uvm/census.sh" > log/census505.txt; head -60 log/census505.txt
savelogs 505
