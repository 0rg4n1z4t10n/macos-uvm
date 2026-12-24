#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$g -t 20 'uptime; tail -3 /tmp/bs3.txt; tail -c 300 /uvm/work/device.log; ls /uvm/work/dd/Build/Products/*; sync'; pkill -f cmd-25[0-3]; $T/vm.sh stop
git -C "$VMM/.." fetch -q --depth 1 origin claude/project-thread-zzi2w0; for f in init.sh shell.sh; do git -C "$VMM/.." show FETCH_HEAD:vmm/recovery/$f > "$VMM/recovery/$f"; done
printf '%s\n' /System/Library/Frameworks/AudioToolbox.framework/Versions/A/XPCServices /System/Library/Frameworks/AudioToolbox.framework/XPCServices > more.txt
cat > fix.sh <<'S'
d=/tmp/uvm-root; $1/tools/addhost.sh $d more.txt; install -o root -g wheel -m 755 $1/guest/* $VMM/recovery/init.sh $VMM/recovery/shell.sh $d/usr/local/uvm/; ls -la $d/System/Library/Frameworks/AudioToolbox.framework
S
$T/withroot.sh "$PWD/root.raw" sudo VMM="$VMM" bash fix.sh $R
export NORUNTIME=1 MEM=9216 BOOT_ARGS="keepsyms=1" VMM_FLAGS=-x; $T/boot.sh "$PWD/runtime.raw,ro" "$PWD/xcode.dmg"; grep -a "UVM-" vm/serial.log | head
$g -t 60 'uptime; sysctl machdep.x2apic_enabled kern.bootargs'
