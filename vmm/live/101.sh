# Our compiled process 1 (vmm/guest) for the first time, with the rewritten vsock device; and facts from Apple's launchd.
B="$GITHUB_WORKSPACE/vmm/ci"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
echo "== tmpfs mount arguments"; find "$(xcrun --show-sdk-path)" -name '*tmpfs*' | head
otool -tV /sbin/mount_tmpfs | grep -B25 "_mount$" | head -60
export UVM_VMM_VSOCK_DEBUG=1
"$B/agenttrial.sh" uvm-1 REBUILD=1 BOOT_TIMEOUT=120
cat vm/vm-up.out | tail -20
grep -a -E "UVM-|uvm-agent|AMFI|panic|initproc" vm/serial.log | cut -c1-220 | head -40
grep -a -i vsock vm/vmm.err | head -40
uc --wait 20 ping
uc exec -- /bin/sh -c 'id; ps ax; mount; ls -la /etc/ /var/run; cat /var/run/uvm-init.txt'
uc exec -- /bin/sh -c 'ifconfig -a; netstat -rn -f inet; cat /etc/resolv.conf; /usr/local/uvm/lookup -p 20 localhost github.com nosuchname.invalid'
uc exec -- /bin/sh -c 'curl -sS -m 15 -o /dev/null -w "%{http_code} dns %{time_namelookup} all %{time_total}\n" https://github.com'
