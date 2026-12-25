# An iPhone that has started once in a VM before: 718's disk, unmounted cleanly, in a new VM. iOS then finds its apps at the paths its database has.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 100 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; $S shutdown all; killall Simulator CoreSimulatorService 2> /dev/null; sleep 2; cd /; rm -rf /uvm/tmp/*; sync; umount /Volumes/uvmdev || umount -f /Volumes/uvmdev; mount | grep -c uvmdev'
down; cp -c work.dmg warm.dmg
simvm > /dev/null || { savelogs 723; exit 1; }
g 'rm -f /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled*.plist'
g -t 1250 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot723.txt; grep -E "^boot|where the time" -A40 log/boot723.txt | grep -v "^PNG\|Detected" | cut -c1-150; ctl get /uvm/tmp/shot.png log/shot723.png
for t in test uitest; do g -t 600 "/usr/local/uvm/app.sh $t"; done; ctl get /uvm/work/uitest.log log/uitest723.log; savelogs 723
