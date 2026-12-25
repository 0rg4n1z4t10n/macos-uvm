#now
# Beside the iPhone's start with all services: its phases and what uses the processors.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 20 'tail -3 /tmp/bs.txt; cut -c1-150 /tmp/profile.txt | tail -26; ps axo time,command | sort -r | head -12 | sed -E "s|/Volumes/ios.*RuntimeRoot|iOS|" | cut -c1-120; launchctl print system/com.apple.audio.coreaudiod | grep -E "state|runs|last exit"'
