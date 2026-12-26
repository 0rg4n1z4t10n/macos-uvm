# 017: Apple's launchd, no amfi argument: does the ad hoc signing get the
# runner past Recovery's library check? DNS through net-dns.sh.
cd "$OUT"; B=$VMM/ci
"$B/vm-down.sh" > /dev/null 2>&1
rm -f vm/uvmrec.cdr; cp -c data.cdr vm/data.cdr
NET=1 CPUS=4 MEM=6G "$B/vm-up.sh" || { tail -40 vm/serial.log | cut -c1-200; exit 1; }
vmsh=$B/vmsh.py
$vmsh -t 200 'for i in $(seq 150); do [ -e /Volumes/uvmdata/runner-env.sh ] && break; sleep 1; done; echo "layer disk after $i s"; /Volumes/uvmdata/net-dns.sh'
$vmsh -t 1200 - < "$GITHUB_WORKSPACE/runner/recovery/ci/vmtest.sh"
"$B/vm-down.sh"
echo "017 done"
