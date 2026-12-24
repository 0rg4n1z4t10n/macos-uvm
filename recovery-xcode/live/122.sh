#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools
$T/vm.sh stop; pkill -f vmsh.py
git -C "$VMM/.." apply $R/vmm.patch; make -C "$VMM/hv" > make.log 2>&1; tail -2 make.log | cut -c1-200
$T/withroot.sh "$PWD/root.raw" sudo install -o root -g wheel -m 755 $R/guest/setup.sh $R/guest/simboot.sh /tmp/uvm-root/usr/local/uvm/
export NORUNTIME=1 MEM=6144 SETUP=true; $T/boot.sh
