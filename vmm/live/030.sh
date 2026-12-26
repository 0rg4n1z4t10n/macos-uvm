# Control channel comparison: serial (shell.sh) against vsock (vsockd.pl), same boot.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vs() { sudo python3 "$GITHUB_WORKSPACE/vmm/ci/vsock.py" -d vm "$@"; }
now() { python3 -c 'import time; print("%.2f" % time.time())'; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; rm -f vm/t0
( until [ -S vm/vsock/connect ]; do sleep 0.1; done; vs -w 300 'echo vsock-first' > log/vsock-first.txt 2>&1; now > log/vsock-first.t ) &
env REBUILD=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"; now > log/serial-ready.t
t=$(now); vmsh 'echo serial-first'; e=$(now)
wait
t0=$(cat vm/t0)
python3 - "$t0" "$(cat log/serial-ready.t)" "$t" "$e" "$(cat log/vsock-first.t 2>/dev/null || echo 0)" <<'P'
import sys; t0, ready, t, e, v = map(float, sys.argv[1:])
print("== serial: shell ready %.1f s after VMM start, first command answered at %.1f s (took %.1f s)" % (ready - t0, e - t0, e - t))
print("== vsock: first command answered %.1f s after VMM start" % (v - t0) if v else "== vsock: no answer")
P
cat log/vsock-first.txt
sleep 30
echo "== latency, 10 commands each"
s=$(now); for i in $(seq 10); do vmsh 'true' > /dev/null; done; echo "serial $(python3 -c "print('%.3f' % (($(now) - $s) / 10))") s per command"
s=$(now); for i in $(seq 10); do vs 'true' > /dev/null; done; echo "vsock $(python3 -c "print('%.3f' % (($(now) - $s) / 10))") s per command"
echo "== copy"
head -c 50000000 /dev/urandom > /tmp/big; head -c 100000 /tmp/big > /tmp/small
s=$(now); vs 'cat > /tmp/big; wc -c < /tmp/big; md5 -q /tmp/big' < /tmp/big; echo "vsock 50 MB in $(python3 -c "print('%.2f' % ($(now) - $s))") s (host md5 $(md5 -q /tmp/big))"
s=$(now); vmsh --put /tmp/small /tmp/small; echo "serial 100 KB in $(python3 -c "print('%.2f' % ($(now) - $s))") s"
s=$(now); vs 'cat /tmp/big' | wc -c; echo "vsock 50 MB out in $(python3 -c "print('%.2f' % ($(now) - $s))") s"
vs 'ps ax | grep -c .; scutil --dns | head -20; cat /etc/resolv.conf'
