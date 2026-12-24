# The network card named by our own process with an entitlement of ours: VM start to an address, a name lookup and an answered request, against naming through configd.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
down
make -C "$GITHUB_WORKSPACE/vmm/hv" -j4 2>&1 | grep -E "error|warning"; make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
export UNCOMPRESS=System/Library/dyld
good=com.apple.security.uvm-names-network-interfaces
image own OC_FLAGS="--own-net-entitlement $good"; grep -a -E "net:|AMFI.*uvm" vm/serial.log | cut -c1-200
outside() {
  rm -f vm/ready.json vm/t0; until [ -s vm/ready.json ]; do sleep 0.02; done
  uc exec --timeout 45 -- /usr/local/uvm/lookup -t github.com 2>/dev/null | python3 -c '
import sys, time
got = [(l.strip(), time.time()) for l in iter(sys.stdin.readline, "")]; t0 = float(open("vm/t0").read())
print("NET %-10s %s" % (sys.argv[1], " | ".join("%s %.2f" % (k, t - t0) for k, t in got)))' "$1"
}
t() { down; outside "$1-$2" & w=$!; sleep 0.2
  case $1 in own) boot own own-$2 BOOT_ARGS=serial=0 OC_FLAGS="--own-net-entitlement $good" ;; configd) boot own configd-$2 BOOT_ARGS=serial=0 ;; esac
  [ -s vm/ready.json ] && wait $w || kill $w; uc exec -- /bin/cat /var/run/uvm-net.txt; }
uc exec -- /bin/sh -c "ls -la /usr/local/uvm; otool -L /usr/local/uvm/lookup"
for k in own configd configd own own configd; do i=$((i + 1)); t $k $i; done
down; boot own debug BOOT_ARGS=serial=0 OC_FLAGS="--own-net-entitlement $good"
sudo tcpdump -i bridge100 -n -tt port 53 or port 67 > dns.txt 2>/dev/null & sleep 1
for i in 1 2 3; do uc exec --timeout 20 -- /usr/local/uvm/lookup -t github.com; uc exec --timeout 20 -- /usr/local/uvm/lookup -t www.wikipedia.org; done
sudo pkill tcpdump; sleep 1; cat dns.txt | head -40
