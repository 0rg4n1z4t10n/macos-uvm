# The iPhone's first start in a VM, with all of iOS's services; the disk it leaves, unmounted cleanly, is what later VMs start from.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; simvm || { savelogs 718; exit 1; }
g 'rm -f /uvm/disabled.plist /private/var/tmp/com.apple.CoreSimulator.SimDevice.*/disabled*.plist; grep -c "I/O error" /var/log/system.log; mount | grep uvmxcode'
g -t 1300 "WAIT=1000 /usr/local/uvm/simboot.sh" > log/boot718.txt; grep -E "^boot|where the time" -A45 log/boot718.txt | grep -v "^PNG\|Detected" | cut -c1-150
g -t 600 "/usr/local/uvm/app.sh sim"
g -t 100 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; $S shutdown all; killall Simulator CoreSimulatorService 2> /dev/null; sleep 2; cd /; rm -rf /uvm/tmp/*; sync; umount /Volumes/uvmdev || umount -f /Volumes/uvmdev; mount | grep -c uvmdev'
down; cp -c work.dmg warm.dmg; du -sm warm.dmg
