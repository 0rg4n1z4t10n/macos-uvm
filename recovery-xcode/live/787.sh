#now
# The bridge anew, now that nanoregistryd can answer.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
cat > bridge2.sh <<'G'
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
grep -v "^ *$" /tmp/bs2.txt | tail -3; ps axo pid,ppid,etime,command | grep -E "SimulatorBridge|nanoregis|bootstatus" | grep -v grep | cut -c1-150
$S spawn booted launchctl list | grep -i "bridge"
b=$(ps axo pid,command | awk '/libexec\/CoreSimulatorBridge/ && !/awk/ {print $1}'); echo "bridge $b"; kill -9 $b
for i in 1 2 3 4 5 6; do sleep 8; echo "-- $i"; ps axo pid,ppid,etime,command | grep -E "SimulatorBridge|nanoregis" | grep -v grep | cut -c1-110; grep -v "^ *$" /tmp/bs2.txt | tail -2; done
G
put bridge2.sh; u -t 110 "bash /tmp/bridge2.sh"
