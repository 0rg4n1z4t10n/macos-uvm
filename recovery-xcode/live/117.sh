#now
cd "$OUT"; arp -an; cat /var/db/dhcpd_leases; ifconfig bridge100; ifconfig vmenet0
grep -a -i "mac\b\|vmnet" vm/vmm.err | head
sleep 20; "$VMM/ci/vmsh.py" -t 15 'mount | grep -v disk3; df -h /uvm; ps axo pid,stat,etime,command | grep -E "mount|umount|setup|nfs" | grep -v grep'
