#now
cd "$OUT"; cat /var/db/dhcpd_leases; ifconfig bridge100 | grep -E "inet |ether|member"; arp -an | grep 192.168
"$VMM/ci/vmsh.py" -t 25 'ifconfig en0 | grep -vE "option|nd6"; netstat -rn -f inet | head -12; ping -c1 -t2 192.168.77.1; ps axo pid,command | grep tcpd | head -3; uptime; which sips'
ping -c2 -t3 192.168.77.2 | tail -2; grep -a vtnet vm/vmm.err | sort | uniq -c | head
