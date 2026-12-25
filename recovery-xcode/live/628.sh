#now
# Ends 626: its restarts wait for the audio service. Why does that crash, and where is the list of switched-off services?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 60 'pkill -x simctl; launchctl print system/com.apple.audio.coreaudiod | grep -E "state|runs|exit|program =|username|signal"; launchctl bootout system/com.apple.audio.coreaudiod; id _coreaudiod; ls -ld /Library/Preferences/Audio /private/var/db/*udio* /Library/Audio/* 2>&1 | head
(/usr/sbin/coreaudiod 2>&1 & p=$!; sleep 5; kill -9 $p) 2>&1 | tail -5; grep -a "coreaudiod" /var/log/system.log | tail -6 | cut -c1-300
find /uvm/root /private/var /Library -name "disabled*.plist" 2> /dev/null | head'
