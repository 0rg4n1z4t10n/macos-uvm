#now
cd "$OUT"; tail -15 vm/serial.log | cut -c1-200; tail -5 vm/vmm.err; date; uptime
ping -c2 -t3 192.168.65.2; showmount -a localhost | head; pgrep -fl uvm-vmm-core | cut -c1-80; ls -t vm/fb | head -3
nfsstat -s | sed -n 1,12p
"$VMM/ci/vmsh.py" -t 15 'mount; ps axo pid,stat,etime,command | grep -E "mount|umount|setup|nfs" | grep -v grep'
