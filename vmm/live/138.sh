# SSH beside vsock in one direct boot, without sshd's penalties for connections that only read its banner.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
[ -f sshkey ] || ssh-keygen -q -t ed25519 -N "" -f sshkey
image ssh SSHKEY=$OUT/sshkey.pub BOOT_ARGS=serial=0
uc exec -- /bin/sh -c 'ls -la /dev/cu* /dev/tty.* /dev/console; ioreg -l -w0 | grep -i -E "virtio.*(console|serial|port)|IOSerialBSD" | head -5'
dev=$(uc exec -- /bin/sh -c 'ls /dev/cu.* 2>/dev/null' | grep -v -i serial | head -1); echo "console device: $dev"
[ -n "$dev" ] && (uc exec -- /usr/local/uvm/uvm-init agent --no-vsock --mux "$dev" > log/mux-agent.txt 2>&1 &)
uc exec -- /bin/sh -c 'grep sshd /etc/passwd /etc/master.passwd; echo "sshd:*:75:75::0:0:sshd:/var/empty:/usr/bin/false" >> /etc/master.passwd; echo "sshd:*:75:75:sshd:/var/empty:/usr/bin/false" >> /etc/passwd; id sshd'
(uc exec -- /usr/sbin/sshd -D -e -f /usr/local/uvm/sshd_config > log/sshd.txt 2>&1 &)
sleep 3
ip=$(uc exec -- /bin/sh -c 'ifconfig en0' | awk '$1 == "inet" {print $2}'); echo "guest address: $ip"
perl -e 'alarm 420; exec @ARGV' sudo python3 "$B/chanbench.py" --vsock vm ${dev:+--stream console=vm/vcon.sock} ${ip:+--ssh root@$ip --ssh-key sshkey --ssh-vsock vm} --json log/channels-ssh.json
cat log/mux-agent.txt log/sshd.txt | head -20
echo "== serial console's shell"
python3 - "$B/vmsh.py" <<'P'
import subprocess, sys, time
def run(*a):
    t = time.time(); r = subprocess.run([sys.executable, sys.argv[1], "-d", "vm", "-t", "60", *a], capture_output=True); return time.time() - t, r
ts = sorted(run("true")[0] for _ in range(10)); print("true: median %.1f ms" % (ts[5] * 1e3))
t, r = run("dd if=/dev/zero bs=1k count=24 2>/dev/null | tr '\\0' 'a' | fold -w 80"); print("24 KB out: %.2f s, exit %d, %d bytes" % (t, r.returncode, len(r.stdout)))
t, r = run("echo out; echo err >&2; exit 3"); print("exit %d stdout %r stderr %r" % (r.returncode, r.stdout, r.stderr))
P
