#now
# Did the lazy timer take (759), who starts diskutil on the Mac, and what the VM's processors do.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
sudo grep -i "lazy\|timer" vm/vmm.err vm/start.log | head -5 | cut -c1-200
for _ in $(seq 40); do p=$(pgrep -x diskutil | head -1); [ -n "$p" ] && { ps -o ppid=,etime=,command= -p "$p"; q=$(ps -o ppid= -p "$p"); ps -o pid=,command= -p $q | cut -c1-120; break; }; sleep 0.2; done
g -t 25 'ps axo time,utime,command | sort -r | head -14 | sed -E "s|/Volumes/ios.*RuntimeRoot/||" | cut -c1-90; tail -4 /tmp/profile.txt | cut -c1-150'
