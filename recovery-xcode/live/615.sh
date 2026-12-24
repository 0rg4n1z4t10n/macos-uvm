# The UI test, and every service that has run.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
g -t 1500 "/usr/local/uvm/app.sh uitest"; ctl get /uvm/work/uitest.log log/uitest.log; ctl get /uvm/work/test.log log/test.log
g "/usr/local/uvm/census.sh" > log/census615.txt; cat log/census615.txt
