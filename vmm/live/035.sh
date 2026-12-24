# vsock: why the host's connection gets no answer. VMM debug log on; both directions.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
env PID1=1 FB=0 VSOCK=1 VMM_FLAGS=-W UVM_VMM_VSOCK_DEBUG=1 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh" > log/035-up.txt 2>&1
sleep 3
timeout 20 sudo python3 "$GITHUB_WORKSPACE/vmm/ci/vsock.py" -d vm -w 10 'echo over vsock'; echo "rc=$?"
sudo rm -f vm/vsock/00000002.000004d2
( sudo nc -lU vm/vsock/00000002.000004d2 > log/vsock-g2h.txt & ); sleep 1; sudo chmod 777 vm/vsock/00000002.000004d2 2>/dev/null
vmsh -t 30 'perl -e '\''socket(my $s, 40, 1, 0) or die "socket $!"; connect($s, pack("CCSLL", 12, 40, 0, 1234, 2)) or die "connect $!"; syswrite($s, "hello from the guest\n"); print "sent\n"'\'''
sleep 2; echo "host got: $(cat log/vsock-g2h.txt)"
vmsh 'sysctl net.vsock; ioreg -c AppleVirtIOSocket -l | grep -v "^ *|  *$" | head -30'
grep -a -v "^$" vm/vmm.err | tail -60
