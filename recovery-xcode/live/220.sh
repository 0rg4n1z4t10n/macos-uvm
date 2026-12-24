cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools
vmsh -t 15 'uptime; tail -5 /tmp/bs.txt; cat /tmp/shot.txt; ls -la /uvm/tmp; sync'; sleep 2
cp vm/serial.log serial-209.log; $T/vm.sh stop
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}'); ls -la $m $m/tmp; sudo du -sh $m/root/Library/Developer/CoreSimulator/Devices/*; cp $m/tmp/shot.png . ; hdiutil detach $d > /dev/null
git -C "$VMM/.." fetch -q --depth 1 origin claude/project-thread-zzi2w0 && git -C "$VMM/.." show FETCH_HEAD:vmm/recovery/shell.sh > "$VMM/recovery/shell.sh"; grep -c killtree "$VMM/recovery/shell.sh"
$T/withroot.sh "$PWD/root.raw" sudo install -o root -g wheel -m 755 "$VMM/recovery/shell.sh" $R/guest/setup.sh $R/guest/simboot.sh $R/guest/tools.sh /tmp/uvm-root/usr/local/uvm/
export NORUNTIME=1 MEM=6144; $T/boot.sh "$PWD/runtime.raw,ro" "$PWD/xcode.dmg"
vmsh -t 170 /usr/local/uvm/tools.sh
