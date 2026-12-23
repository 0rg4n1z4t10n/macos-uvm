#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; T=$GITHUB_WORKSPACE/recovery-xcode/tools
pkill -f cmd-110.sh; $T/vm.sh stop; pkill -f vmsh.py
D='WindowServer|/System/Installation/|LCA\.app|Recovery\.app|RecoveryOS.Agent|loginwindow|Setup.Assistant|Installer.Progress|Language.Chooser|recoveryosd'
$T/withroot.sh "$PWD/root.raw" sudo python3 $T/launchjobs.py /tmp/uvm-root --disable "$D" --disable-file $T/drop.txt --add com.github.uvm.init=/usr/local/uvm/init.sh > jobs3.txt; grep -v "^off" jobs3.txt | cut -c1-140
export NORUNTIME=1 MEM=6144; $T/boot.sh
vmsh -t 60 'sysctl hw.optional.avx2_0; launchctl managername; launchctl manageruid; id; df -h; ls /dev/disk*; ifconfig en0; ipconfig getifaddr en0'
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
