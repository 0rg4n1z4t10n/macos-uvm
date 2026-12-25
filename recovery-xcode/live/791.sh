#now
# 780's iPhone shut down and its disk kept as started.dmg, for the next VM.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
while pgrep -f cmd-788.sh > /dev/null; do sleep 3; done
u -t 100 "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl shutdown all"
g -t 60 'killall CoreSimulatorService simctl; sleep 2; w=$(cd -P /uvm && pwd); cd /; rm -rf /uvm/tmp/*; sync; umount "$w" || umount -f "$w"; mount | grep -c uvmdev'
pkill -KILL -f cmd-780.sh; down > /dev/null 2>&1; sleep 2; mv work.dmg started.dmg; ls -l started.dmg
