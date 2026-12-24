#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
pkill -f cmd-237.sh; pkill -f vm.sh; $T/vm.sh stop
$T/withroot.sh "$PWD/BaseSystem.cdr" cp /tmp/uvm-root/System/Library/LaunchDaemons/com.apple.opendirectorydInstaller.plist . ; ls -la com.apple.opendir*
cat > fix.sh <<'S'
d=/tmp/uvm-root; L=$d/System/Library/LaunchDaemons; rm -f $L/com.apple.opendirectoryd.plist; install -o root -g wheel -m 644 com.apple.opendirectorydInstaller.plist $L/; rm -rf $d/System/Library/Templates/Data/private/var/db/dslocal
S
$T/withroot.sh "$PWD/root.raw" sudo bash fix.sh
export NORUNTIME=1 MEM=9216; $T/boot.sh "$PWD/runtime.raw,ro" "$PWD/xcode.dmg"
$g -t 100 'date; uptime; ls /usr/local/uvm; ifconfig en0 | grep "inet "'
