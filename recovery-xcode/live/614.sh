# The iPhone starts in the VM, then the app's unit tests.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
g -t 1300 "WAIT=1200 /usr/local/uvm/simboot.sh" || exit 1
ctl get /uvm/tmp/shot.png log/shot614.png
g -t 1500 "/usr/local/uvm/app.sh test"; g "/usr/local/uvm/census.sh" > log/census614.txt; savelogs 614
