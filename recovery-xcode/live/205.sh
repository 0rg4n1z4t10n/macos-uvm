#now
while pgrep -f cmd-204.sh > /dev/null; do sleep 1; done
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 100 - <<'S'
export HOME=/var/root; R="/uvm/runtime/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 18.5.simruntime/Contents/Resources/RuntimeRoot"
time cat "$R/sbin/launchd_sim" "$R/usr/lib/dyld_sim" | wc -c
D=/uvm/simcaches/dyld/24H241/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77; ls -la $D
time head -c 100000000 "$(ls -S $D/* | head -1)" | wc -c
rm -rf /Library/Developer/CoreSimulator/Profiles/DeviceTypes/Apple\ Vision*
simctl=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
id=$(ls /var/root/Library/Developer/CoreSimulator/Devices | grep -- - | head -1); t0=$SECONDS
$simctl boot $id > /tmp/boot.txt 2>&1 & p=$!
while kill -0 $p 2>/dev/null; do echo "$((SECONDS-t0)) s: $(ps axo pid,ppid,stat,wchan,%cpu,rss,comm | grep -E "launchd_sim|_sim$" | grep -v grep | tr '\n' ';')"; sleep 4; done; cat /tmp/boot.txt; $simctl list devices | grep $id
which sample spindump lldb vmmap log dtrace; ls /usr/bin | wc -l
S
grep -a "launchd_sim\|nfs" vm/serial.log | tail -12 | cut -c1-260
