#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
grep -a "MAC" vm/serial.log vm/vmm.err | head -5
m=$(grep -ahoE "MAC: [0-9a-f:]+" vm/serial.log vm/vmm.err | head -1 | cut -c6-); m=${m:-1e:9b:a8:81:65:07}; echo "use $m"
tail -4 vm/serial.log | cut -c1-160
for i in 1 2 3; do vmsh -t 20 "ifconfig en0 ether $m; sleep 1; ipconfig set en0 DHCP; sleep 4; ifconfig en0 | grep -E 'ether|inet '; ping -c2 -t3 192.168.65.1; mount | grep uvm" && break; done
ping -c2 -t3 192.168.65.2 | tail -2
