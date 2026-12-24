# User lookups need opendirectoryd, which recovery doesn't start; start it.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vmsh 'ls -la /usr/libexec/opendirectoryd; launchctl print system/com.apple.opendirectoryd 2>&1 | head -5; ls /System/Library/LaunchDaemons | grep -i opendir'
vmsh -t 40 'launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.opendirectoryd.plist 2>&1; launchctl kickstart system/com.apple.opendirectoryd 2>&1; sleep 3; pgrep -l opendirectoryd || { /usr/libexec/opendirectoryd > /tmp/od.log 2>&1 & sleep 3; }; pgrep -l opendirectoryd; id sshd; id root'
vmsh '/usr/sbin/sshd -t -f /tmp/uvm-ssh/sshd_config && /usr/sbin/sshd -f /tmp/uvm-ssh/sshd_config -E /tmp/uvm-ssh/sshd.log; sleep 1; cat /tmp/uvm-ssh/sshd.log; ps ax | grep sshd | grep -v grep'
ip=192.168.65.2; o="-i ssh/client -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10"
time ssh $o root@"$ip" 'uname -a; echo ssh works; id'
time scp $o /tmp/rnd root@"$ip":/tmp/rnd && vmsh 'ls -l /tmp/rnd'
ssh $o root@"$ip" 'curl -sI https://github.com | head -3; nc -z -w5 github.com 443 && echo outbound ok'
vmsh 'cat /tmp/uvm-ssh/sshd.log; tail -5 /tmp/od.log 2>/dev/null'
