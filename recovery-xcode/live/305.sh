cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
export NORUNTIME=1; $T/boot.sh "$PWD/runtime.raw,ro" "$PWD/xcode.dmg"; grep -a "UVM-INIT" vm/serial.log
tar -C $R -czf app.tgz app; $g -i app.tgz 'cd /uvm; rm -rf app; tar xz; uptime; ls app; ls /var/root/Library/Developer/CoreSimulator/Devices'
$g -t 10 '(bash /usr/local/uvm/app.sh sim > /tmp/sim.txt 2>&1 < /dev/null &) ; echo started'
