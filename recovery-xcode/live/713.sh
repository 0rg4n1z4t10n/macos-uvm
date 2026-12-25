# The app built for the Simulator, the iPhone's first start in a new VM with all of iOS's services, unit tests, UI test, signing by certificate name.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm || { savelogs 713; exit 1; }
g 'rm -f /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled*.plist; ls /private/var/tmp/com.apple.CoreSimulator.SimDevice.*'
g -t 1200 "/usr/local/uvm/app.sh sim"
g -t 800 "WAIT=700 /usr/local/uvm/simboot.sh" > log/boot713.txt; grep -E "^boot|where the time" -A40 log/boot713.txt | grep -v "^PNG\|Detected" | cut -c1-150; ctl get /uvm/tmp/shot.png log/shot713.png
for t in test uitest; do g -t 600 "/usr/local/uvm/app.sh $t"; done; ctl get /uvm/work/uitest.log log/uitest713.log
g "/usr/local/uvm/census.sh" > log/census713.txt; savelogs 713
g -t 300 /usr/local/uvm/sign.sh | sed -n "/== certificate/,\$p"
