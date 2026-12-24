# First our process 1 without entitlements, then the same with AMFI told to stand aside (for the interface naming entitlement).
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
B="$GITHUB_WORKSPACE/vmm/ci"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
export UVM_VMM_VSOCK_DEBUG=1
look() {
  grep -a -E "UVM-|uvm-agent|net:|dns:|AMFI.*(uvm|valid|bail)|panic|initproc" vm/serial.log | cut -c1-220 | head -30
  uc --wait 10 ping
  uc exec -- /bin/sh -c 'id; ps ax; cat /var/run/uvm-init.txt; ifconfig en0; netstat -rn -f inet; cat /etc/resolv.conf; /usr/local/uvm/lookup -p 20 localhost github.com nosuchname.invalid'
  uc exec -- /bin/sh -c 'curl -sS -m 15 -o /dev/null -w "%{http_code} dns %{time_namelookup} all %{time_total}\n" https://github.com'
}
"$B/agenttrial.sh" uvm-2 REBUILD=1 BOOT_TIMEOUT=100
[ -s vm/ready.json ] || tail -5 vm/serial.log
look; grep -a "vsock.*[0-9] " vm/vmm.err | grep -v "byte read" | tail -40
"$B/agenttrial.sh" uvm-amfi BOOT_TIMEOUT=100 BOOT_ARGS="serial=3 amfi_get_out_of_my_way=1"
look
uc exec -- /bin/sh -c 'mount; ls -la /etc/ /var/run /Volumes; ls /dev/cu.*; which md5 dd stty dig host sshd sftp-server; sysctl kern.hostname'
