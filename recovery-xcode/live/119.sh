#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools
$T/vm.sh stop; pkill -f vmsh.py
cat > fix.sh <<'S'
d=/tmp/uvm-root
install -o root -g wheel -m 755 $1/guest/*.sh $d/usr/local/uvm/
cp -p /usr/libexec/sysmond $d/usr/libexec/; cp /System/Library/LaunchDaemons/com.apple.sysmond.plist $d/System/Library/LaunchDaemons/
S
$T/withroot.sh "$PWD/root.raw" sudo bash fix.sh $R
export NORUNTIME=1 MEM=6144 SETUP="ifconfig en0; ping -c2 -t3 192.168.65.1"; $T/boot.sh
grep -a vtnet vm/vmm.err | head -3
