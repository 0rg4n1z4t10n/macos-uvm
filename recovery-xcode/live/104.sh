cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
cat > q1.sh <<'S'
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
export HOME=/var/root
launchctl print user/0 | head -30
echo "== simctl"; $S list runtimes; echo rc $?; $S list devicetypes | head -5
ps axo pid,ppid,user,command | grep -i sim | grep -v grep
launchctl list | grep -i sim; launchctl print system | grep -i coresim
echo "== log"; log show --last 2m --style compact --predicate 'process CONTAINS "CoreSim" OR process == "simctl" OR eventMessage CONTAINS "CoreSimulator"' 2>&1 | tail -25
ls -la /var/root/Library /var/root/Library/Logs/CoreSimulator 2>&1; tail -30 /var/root/Library/Logs/CoreSimulator/CoreSimulator.log
S
vmsh -t 180 - < q1.sh
