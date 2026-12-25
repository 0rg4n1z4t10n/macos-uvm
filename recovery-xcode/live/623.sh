# Without the crash reporter and with dtarbiter's folder right: the iPhone, the unit tests, the UI test.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; DEMAND=1 "$T/mkmap.sh" all cache jobs files 2>&1 | tail -1 | cut -c1-120
simvm || exit 1
g -t 1200 "/usr/local/uvm/app.sh sim"
g -t 1300 "WAIT=1200 /usr/local/uvm/simboot.sh" > log/boot623.txt; grep -E "^boot|processor time" -A8 log/boot623.txt | cut -c1-170; ctl get /uvm/tmp/shot.png log/shot623.png
g -t 1500 "/usr/local/uvm/app.sh test"; ctl get /uvm/work/test.log log/test623.log
g -t 1500 "/usr/local/uvm/app.sh uitest"; ctl get /uvm/work/uitest.log log/uitest623.log
g "/usr/local/uvm/census.sh" > log/census623.txt; cat log/census623.txt; savelogs 623
