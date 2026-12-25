#now
ps -axo pid,ppid,stat,etime,command | grep -E "hdiutil|cmd-|umount|hostfs|sudo|uvm|diskimages" | grep -v grep | cut -c1-200; ls -la svc* theirs | head -20; mount | tail -5; tail -5 vm-hfs-base-1/*.log vm-hfs-base-1/vmm.err 2> /dev/null | cut -c1-200
