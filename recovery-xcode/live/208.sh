#now
cd "$OUT"; ping -c2 -t3 192.168.77.2 | tail -2; tail -2 vm/serial.log | cut -c1-160; grep -vE "fbuf|vmx_set|vcpu" vm/vmm.err | tail -5; ps axo pid,etime,%cpu,time,command | grep uvm-vmm-core | grep -v "grep\|sudo" | cut -c1-60; nfsstat -s | sed -n 3,5p; netstat -an | grep 2049
v=$(mount | awk '/Volumes\/iOS_22F77/ {print $1}'); r=$(diskutil info $v | awk '/APFS Physical Store:/ {print $NF}'); echo "$v on $r"; diskutil list ${r%s*} | head; diskutil info ${r%s*} | grep -iE "protocol|block size|disk size"
for d in rdisk disk; do sudo dd if=/dev/${r/disk/$d} of=/dev/null bs=1m count=300 skip=3000 2>&1 | tail -1; done
ls -la /Library/Developer/CoreSimulator/Images/ | head; df -h / | tail -1; vm_stat | head -5
