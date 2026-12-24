# Why several commands at once take 0.3 s over vsock, with the device's packet trace; and what sshd waits for.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
python3 - > log/amfi-strings.txt <<'P'
import mmap, re
f = open("/System/Library/KernelCollections/BootKernelExtensions.kc", "rb"); m = mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ)
at = -1
while (at := m.find(b"bailing out because of restricted", at + 1)) >= 0:
    lo = max(0, at - 40000); print("== at", at)
    for x in re.finditer(rb"[ -~]{5,}", m[lo:at + 40000]): print(lo + x.start(), x.group().decode())
P
wc -l log/amfi-strings.txt
export UVM_VMM_VSOCK_DEBUG=1
[ -f sshkey ] || ssh-keygen -q -t ed25519 -N "" -f sshkey
image vstrace SSHKEY=$OUT/sshkey.pub
bench() { sudo perl -e 'alarm 120; exec @ARGV' python3 "$B/chanbench.py" --vsock vm --only "$1" 2>&1 | grep -v "^times\|^ *vsock"; }
echo "== alone"; bench "true,1x true,4x true,16x true"
echo "== with the device repeating requests only until the guest is heard"
sum=$(md5 -q "$GITHUB_WORKSPACE/vmm/hv/build/uvm-vmm-core"); make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 > make.log 2>&1 || grep -A3 error make.log | head; echo "VMM before $sum, now $(md5 -q "$GITHUB_WORKSPACE/vmm/hv/build/uvm-vmm-core")"
cp vm/vmm.err log/121-vsock-before.txt; boot vstrace vstrace-b; bench "true,1x true,4x true,16x true"
echo "== with a ping every 5 ms beside it"
sudo python3 -c '
import sys, time; sys.path.insert(0, sys.argv[1]); import uvmctl
ep = uvmctl.VsockEndpoint("vm") if hasattr(uvmctl, "VsockEndpoint") else None
end = time.time() + 40
while time.time() < end: uvmctl.ping(ep); time.sleep(0.005)' "$B" & p=$!
sleep 1; bench "4x true"; sudo kill $p; wait $p
echo "== four at once, traced"
n=$(wc -l < vm/vmm.err); sudo python3 - "$B" <<'P'
import sys, threading, time
sys.path.insert(0, sys.argv[1]); import chanbench, uvmctl
eps = [n for n in dir(uvmctl) if "ndpoint" in n]; print(eps)
P
date +%s.%N
for r in 1 2 3; do for i in 1 2 3 4; do ( s=$(python3 -c 'import time; print(time.time())'); uc exec -- /usr/bin/true; python3 -c "import time; print('run $r.$i %.3f' % (time.time()-$s))" ) & done; wait; done
tail -n +$((n + 1)) vm/vmm.err > log/121-vsock-trace.txt; wc -l log/121-vsock-trace.txt
uc exec -- /bin/sh -c 'for i in 1 2 3 4 5; do /usr/bin/true & done; s=$(perl -MTime::HiRes=time -e "print time"); wait; for n in 1 4 16; do perl -MTime::HiRes=time -e "\$n = shift; for (1..5) { \$t = time; for (1..\$n) { exec \"/usr/bin/true\" unless fork } 1 while wait > 0; printf \"%d at once in the guest alone: %.1f ms\n\", \$n, (time - \$t) * 1000 }" $n; done'
echo "== ssh"
uc exec -- /bin/sh -c 'echo "sshd:*:75:75::0:0:sshd:/var/empty:/usr/bin/false" >> /etc/master.passwd; echo "sshd:*:75:75:sshd:/var/empty:/usr/bin/false" >> /etc/passwd'
(uc exec -- /usr/sbin/sshd -D -ddd -e -f /usr/local/uvm/sshd_config 2>&1 | python3 "$B/ts.py" log/121-sshd.txt > /dev/null &) ; sleep 2
ip=$(uc exec -- /bin/sh -c 'ifconfig en0' | awk '$1 == "inet" {print $2}')
time perl -e 'alarm 60; exec @ARGV' ssh -v -i sshkey -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@$ip /usr/bin/true 2>&1 | python3 "$B/ts.py" log/121-ssh.txt > /dev/null
cut -c1-150 log/121-ssh.txt | tail -30; echo; cut -c1-150 log/121-sshd.txt | tail -60
