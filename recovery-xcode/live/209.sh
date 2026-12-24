#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools
$T/vm.sh stop; pkill -f vmsh.py; pkill -f cmd-20
time $T/runtime.sh
$T/withroot.sh "$PWD/root.raw" sudo install -o root -g wheel -m 755 $R/guest/setup.sh $R/guest/simboot.sh /tmp/uvm-root/usr/local/uvm/
export NORUNTIME=1 MEM=6144 SETUP="/usr/local/uvm/setup.sh -n /Applications/Xcode_16.4.app"; $T/boot.sh "$PWD/runtime.raw,ro"
vmsh -t 240 'WAIT=60 /usr/local/uvm/simboot.sh'
grep -a -B2 -A3 "corpse" vm/serial.log | cut -c1-300
