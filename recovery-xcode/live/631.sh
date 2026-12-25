#now
# Why coreaudiod aborts. 629 ends here: without the audio service iOS's launchd only logs.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
pkill -f "cmd-629.sh"
g -t 280 'S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; pkill -x simctl; tail -400 /uvm/root/Library/Developer/CoreSimulator/Devices/*/data/Library/Logs/system.log 2> /dev/null | cut -c17-150 | sort | uniq -c | sort -rn | head -5
printf "run\nbt 40\nregister read rdi rsi\nimage lookup -a \$pc\nquit\n" > /tmp/l.cmds
xcrun lldb -b -s /tmp/l.cmds /usr/sbin/coreaudiod 2>&1 | grep -v "^ *$" | cut -c1-230 | tail -70
ls -la /System/Library/Frameworks/AudioToolbox.framework/XPCServices /System/Library/Frameworks/CoreAudio.framework/Versions/A/XPCServices /System/Library/Components /System/Library/Audio /Library/Audio 2>&1 | cut -c1-120 | head -60'
echo "== this Mac"; ls /System/Library/Frameworks/AudioToolbox.framework/XPCServices /System/Library/Frameworks/CoreAudio.framework/Versions/A/XPCServices /System/Library/Components /System/Library/Audio 2>&1 | head -60; ps axo user,command | grep -i "[c]oreaudio"
