#now
while pgrep -f "cmd-102.sh|cmd-104.sh" > /dev/null; do sleep 1; done; "$GITHUB_WORKSPACE/recovery-xcode/tools/vm.sh" stop
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
$GITHUB_WORKSPACE/recovery-xcode/tools/boot.sh
vmsh -t 60 'sysctl hw.optional.avx2_0; launchctl managername; launchctl manageruid; id; df -h; ls /dev/disk*'
cat > q1.sh <<'S'
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
export HOME=/var/root
launchctl print user/0 | head -30
echo "== simctl"; $S list runtimes; echo rc $?; $S list devicetypes | head -5
ps axo pid,ppid,user,command | grep -i sim | grep -v grep
launchctl list | grep -i sim; launchctl print system | grep -i coresim
ls -la /var/root/Library /var/root/Library/Logs/CoreSimulator 2>&1; tail -30 /var/root/Library/Logs/CoreSimulator/CoreSimulator.log
S
vmsh -t 180 - < q1.sh
"$VMM/ci/vmsh.py" --put $GITHUB_WORKSPACE/recovery-xcode/guest/simboot.sh /tmp/simboot.sh
vmsh -t 300 'bash /tmp/simboot.sh'
