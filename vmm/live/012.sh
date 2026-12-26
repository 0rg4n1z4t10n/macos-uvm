# SSH over virtio-net (vmnet shared mode; the VMM runs as root).
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
rm -rf vm/fb/*
sudo rm -f /var/db/dhcpd_leases
time NET=1 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"
vmsh 'ifconfig -a; netstat -rn 2>&1 | head; ls /System/Library/Extensions | grep -i virt; kextstat 2>/dev/null | grep -i virt'
vmsh -t 60 'ipconfig set en0 DHCP; for i in $(seq 30); do a=$(ipconfig getifaddr en0) && break; sleep 1; done; echo "en0 address: $a after $i s"; ifconfig en0'
sudo cat /var/db/dhcpd_leases; ifconfig bridge100 2>&1 | head -8
mkdir -p ssh && rm -f ssh/*
ssh-keygen -q -t ed25519 -N '' -f ssh/host_ed25519 && ssh-keygen -q -t ed25519 -N '' -f ssh/client
printf 'Port 22\nHostKey /tmp/uvm-ssh/host_ed25519\nPermitRootLogin yes\nAuthorizedKeysFile /tmp/uvm-ssh/authorized_keys\nStrictModes no\nUsePAM no\nPasswordAuthentication no\nPidFile /tmp/uvm-ssh/sshd.pid\nSubsystem sftp /usr/libexec/sftp-server\n' > ssh/sshd_config
cp ssh/client.pub ssh/authorized_keys
for f in host_ed25519 sshd_config authorized_keys; do "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" --put "ssh/$f" "/tmp/uvm-ssh/$f"; done
vmsh 'chmod 600 /tmp/uvm-ssh/host_ed25519; ls -la /tmp/uvm-ssh /usr/libexec/sftp-server /var/empty 2>&1; mkdir -p /var/empty; /usr/sbin/sshd -t -f /tmp/uvm-ssh/sshd_config && /usr/sbin/sshd -f /tmp/uvm-ssh/sshd_config -E /tmp/uvm-ssh/sshd.log; sleep 1; cat /tmp/uvm-ssh/sshd.log; ps ax | grep sshd | grep -v grep'
ip=$(sudo grep -A3 'name=' /var/db/dhcpd_leases | awk -F= '/ip_address/ {print $2; exit}')
echo "guest ip: $ip"
time ssh -i ssh/client -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 root@"$ip" 'uname -a; echo ssh works; id'
dd if=/dev/urandom of=/tmp/rnd bs=1m count=50 2>/dev/null; time scp -i ssh/client -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null /tmp/rnd root@"$ip":/tmp/rnd && vmsh 'ls -l /tmp/rnd'
vmsh 'cat /tmp/uvm-ssh/sshd.log'
