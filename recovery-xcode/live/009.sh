#now
pkill -f cmd-8.sh; pgrep -fl uvm-vmm-core || echo "no VM running"
ps axo pid,ppid,etime,%cpu,stat,command | grep -E "cmd-|mkroot|mkxcode|hdiutil|diskutil|rsync|missing|dyld_info|xcodebuild|find /tmp" | grep -v grep | cut -c1-170; ls -la $OUT | grep raw; mount | grep -E "uvmdev|tmp/"
