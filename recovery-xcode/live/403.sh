cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$T/boot.sh || $T/boot.sh
tar -C $R -czf app.tgz app; $g -i app.tgz 'cd /uvm; rm -rf app; tar xz; uptime; ls app; ls /var/root/Library/Developer/CoreSimulator/Devices'
$g -t 60 'time dd if=/uvm/runtime/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS\ 18.5.simruntime/Contents/Resources/RuntimeRoot/usr/lib/dyld_sim of=/dev/null bs=1m; dmesg | grep -i "MarkFailed\|I/O error" | tail -3'
$g -t 10 '(bash /usr/local/uvm/app.sh sim > /tmp/sim.txt 2>&1 < /dev/null &) ; echo started'
