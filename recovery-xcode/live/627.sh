#now
# What a restart waits for, and where launchd_sim keeps its list of switched-off services; then 626 is stopped, its restarts take too long.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 200 'd=$(ls -d /uvm/root/Library/Developer/CoreSimulator/Devices/*-*/data | head -1)
echo "== lists"; grep -rl fitnesscoachingd $d/var $d/private $d/Library/Preferences $d/../*.plist /private/var/db/com.apple.xpc.launchd /private/var/root/Library 2> /dev/null | head; ls $d $d/var $d/var/db 2>&1 | tr "\n" " "
for i in 1 2 3; do for n in simctl com.apple.CoreSimulator.CoreSimulatorService launchd_sim SimLaunchHost.x86; do for p in $(pgrep -f "$n" | head -3); do ps -o pid=,stat=,etime=,time=,command= -p $p | cut -c1-150; sample $p 1 -file /tmp/w.$p > /dev/null 2>&1; [ $i = 1 ] && sed -n "/^Call graph/,/^Total number/p" /tmp/w.$p | sed -E "s/ load address.*//; s/\+ [0-9]+ +\[0x[0-9a-f]+\]//" | grep -vE "mach_msg|CFRunLoop|start_wqthread|workq|kevent" | cut -c1-150 | head -40; done; done; date; ps axo pid | wc -l; sleep 10; done
tail -12 /var/root/Library/Logs/CoreSimulator/CoreSimulator.log | cut -c1-300; tail -5 /var/log/system.log | cut -c1-250'
