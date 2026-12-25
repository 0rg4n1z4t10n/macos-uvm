# The app built for the Simulator, the iPhone's first start in a new VM, unit tests, UI test, signing by certificate name.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm || { savelogs 711; exit 1; }
g -t 1200 "/usr/local/uvm/app.sh sim"
g -t 1000 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot711.txt; grep -E "^boot|where the time" -A22 log/boot711.txt | grep -v "^PNG\|Detected" | cut -c1-170; ctl get /uvm/tmp/shot.png log/shot711.png
for t in test uitest; do g -t 900 "/usr/local/uvm/app.sh $t"; done; ctl get /uvm/work/uitest.log log/uitest711.log
g "/usr/local/uvm/census.sh" > log/census711.txt; savelogs 711
g -t 600 /usr/local/uvm/sign.sh | sed -n "/== certificate/,\$p"
