# sshd needs its privilege-separation user.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vmsh 'ls -la /etc/passwd /var/db/dslocal/nodes/Default/users 2>&1 | head -5; grep -c . /etc/passwd; grep -i sshd /etc/passwd /etc/group'
vmsh 'dscl . -create /Users/sshd UniqueID 75 && dscl . -create /Users/sshd PrimaryGroupID 75 && dscl . -create /Users/sshd NFSHomeDirectory /var/empty && dscl . -create /Users/sshd UserShell /usr/bin/false; echo "dscl rc=$?"; id sshd'
vmsh 'id sshd || { echo "sshd:*:75:75::0:0:sshd:/var/empty:/usr/bin/false" >> /etc/passwd; echo "_sshd:*:75:" >> /etc/group; id sshd; }'
vmsh '/usr/sbin/sshd -t -f /tmp/uvm-ssh/sshd_config && /usr/sbin/sshd -f /tmp/uvm-ssh/sshd_config -E /tmp/uvm-ssh/sshd.log; sleep 1; cat /tmp/uvm-ssh/sshd.log; ps ax | grep sshd | grep -v grep'
ip=192.168.65.2
time ssh -i ssh/client -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 root@"$ip" 'uname -a; echo ssh works; id'
time scp -i ssh/client -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null /tmp/rnd root@"$ip":/tmp/rnd && vmsh 'ls -l /tmp/rnd'
time ssh -i ssh/client -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@"$ip" 'curl -sI https://github.com | head -3; nc -z -w5 github.com 443 && echo outbound ok'
vmsh 'cat /tmp/uvm-ssh/sshd.log'
