# SSH beside vsock in one direct boot, without sshd's penalties for connections that only read its banner.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
[ -f sshkey ] || ssh-keygen -q -t ed25519 -N "" -f sshkey
image ssh SSHKEY=$OUT/sshkey.pub BOOT_ARGS=serial=0
uc exec -- /bin/sh -c 'grep sshd /etc/passwd /etc/master.passwd; echo "sshd:*:75:75::0:0:sshd:/var/empty:/usr/bin/false" >> /etc/master.passwd; echo "sshd:*:75:75:sshd:/var/empty:/usr/bin/false" >> /etc/passwd; id sshd'
(uc exec -- /usr/sbin/sshd -D -e -f /usr/local/uvm/sshd_config > log/sshd.txt 2>&1 &)
sleep 3
ip=$(uc exec -- /bin/sh -c 'ifconfig en0' | awk '$1 == "inet" {print $2}'); echo "guest address: $ip"
perl -e 'alarm 420; exec @ARGV' sudo python3 "$B/chanbench.py" --vsock vm ${ip:+--ssh root@$ip --ssh-key sshkey --ssh-vsock vm} --json log/channels-ssh.json
cat log/sshd.txt | head -20
