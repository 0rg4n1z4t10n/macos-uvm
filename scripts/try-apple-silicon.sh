#!/bin/bash
# uvm on an Apple silicon Mac with the installed PKG: the base (taken from the boot test app's folder when it has one, else made
# from Apple's files, about 1.7 GB), a command in a VM with its output and exit code, the time of a second start, and the network:
# the VM reaches the internet but neither this Mac's own address nor its localhost. Prints one line per check and, at the end,
# "uvm on Apple silicon works" when all passed. Removes nothing; `uvm rmi recovery:arm64` and the folder named at the end do.
set -uo pipefail
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
secs() { python3 -c 'import time; print(round(time.time() - '"$1"', 2))' 2> /dev/null || echo "?"; }
now() { python3 -c 'import time; print(time.time())' 2> /dev/null || date +%s; }
work=$(mktemp -d)
uvm --version
[ "$(uname -m)" = arm64 ] || { echo "FAIL: this is for Apple silicon Macs"; exit 1; }
uvm recovery base 2>&1 | tee "$work/base.txt"; st=${PIPESTATUS[0]}
check "the base is there (uvm recovery base)" '[ $st = 0 ] && grep -q "^ready: uvm run" "$work/base.txt"'
[ $fail = 0 ] || { echo "Its log: ~/Library/Application Support/macos-uvm/cache/bases/arm64-direct/make-base.log"; exit 1; }
t=$(now)
uvm run --rm recovery:arm64 -- /bin/sh -c 'sw_vers -productVersion; echo uvm-ok; exit 3' > "$work/run.txt" 2>&1; st=$?
cat "$work/run.txt" | tail -5
check "a command runs in the VM, its output and exit code come back ($(secs "$t") s with the first start)" '[ $st = 3 ] && grep -qx uvm-ok "$work/run.txt"'
t=$(now)
uvm run --rm recovery:arm64 -- /usr/bin/true > /dev/null 2>&1; st=$?
check "a second start to the first command's answer: $(secs "$t") s" '[ $st = 0 ]'
port=$((20000 + RANDOM % 20000)); : > "$work/reached"
python3 - "$port" "$work/reached" <<'PY' &
import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("0.0.0.0", int(sys.argv[1]))); s.listen(8)
while True:
    c, a = s.accept(); open(sys.argv[2], "a").write("from %s to %s\n" % (a[0], c.getsockname()[0])); c.close()
PY
listener=$!
mac=$(ipconfig getifaddr en0 2> /dev/null || ipconfig getifaddr en1 2> /dev/null || echo 192.0.2.2)
NET=user uvm run --rm recovery:arm64 -- /bin/sh -c \
  "curl -s -m 15 -o /dev/null -w 'internet %{http_code}\n' http://www.apple.com/
   curl -s -m 5 http://$mac:$port/ > /dev/null && echo reached-the-mac || echo mac-refused
   curl -s -m 5 http://192.168.127.254:$port/ > /dev/null && echo reached-the-host || echo host-refused" > "$work/net.txt" 2>&1
kill $listener 2> /dev/null; wait $listener 2> /dev/null
tail -4 "$work/net.txt"
check "with NET=user the VM reaches the internet" 'grep -qE "^internet [23]0[0-9]$" "$work/net.txt"'
check "it can't reach this Mac's own address" 'grep -q "^mac-refused$" "$work/net.txt" && ! grep -q "to $mac" "$work/reached"'
check "it can't reach this Mac's localhost through the network's gateway" 'grep -q "^host-refused$" "$work/net.txt" && ! grep -q "to 127.0.0.1" "$work/reached"'
echo "uvm keeps its files in ~/Library/Application Support/macos-uvm; a failed start's logs are in its cache/run-logs/last"
if [ $fail = 0 ]; then echo "uvm on Apple silicon works"; else echo "Something failed: please send all of the lines above"; fi
exit $fail
