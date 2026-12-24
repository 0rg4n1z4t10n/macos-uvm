#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools
pkill -f cmd-220.sh; pkill -f vm.sh; $T/vm.sh stop; pkill -f vmsh.py; sleep 1
$T/putdevice.sh
$T/withroot.sh "$PWD/root.raw" sudo install -o root -g wheel -m 755 $R/guest/simboot.sh /tmp/uvm-root/usr/local/uvm/
export NORUNTIME=1 MEM=6144; $T/boot.sh "$PWD/runtime.raw,ro" "$PWD/xcode.dmg"
vmsh -t 280 WAIT=150 /usr/local/uvm/simboot.sh
