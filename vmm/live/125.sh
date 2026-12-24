# The network card named by our own process with an entitlement of ours: VM start to an address, a name lookup and an answered request, where the first lookup's time goes, and what reading files ahead (uvm-start) saves.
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
  boot $1 $1-$2 BOOT_ARGS=${3:-serial=0} OC_FLAGS="--own-net-entitlement $good"
  [ -s vm/ready.json ] && wait $w || kill $w; uc exec -- /bin/cat /var/run/uvm-net.txt; }
( sleep 1; until ifconfig bridge100 > /dev/null 2>&1; do sleep 0.2; done; exec sudo tcpdump -i bridge100 -l -n -tt port 53 or port 67 or arp > dns.txt 2>tcpdump.err ) & t own 1
for i in 1 2 3; do for n in github.com www.wikipedia.org; do uc exec --timeout 20 -- /usr/local/uvm/lookup -t $n; done; done
sudo pkill tcpdump; sleep 1; echo "VM started $(cat vm/t0)"; head -40 dns.txt; tail -3 tcpdump.err
uc exec -- /usr/local/uvm/resident -l /System/Library/dyld/dyld_shared_cache_x86_64 /System/Library/dyld/dyld_shared_cache_x86_64.01 /usr/lib/dyld /usr/local/uvm/uvm-init /usr/local/uvm/uvm-net /usr/local/uvm/lookup /usr/bin/true /bin/sh /bin/bash > warm.txt
wc warm.txt; awk 'NF == 2 {n += $2} END {print n / 1024 " MB"}' warm.txt; cp warm.txt log/
image warm WARM=$OUT/warm.txt OC_FLAGS="--own-net-entitlement $good"
uc exec -- /bin/sh -c "ls -la /sbin/launchd* /usr/local/uvm; cat /var/run/uvm-init.txt"
for k in warm own own warm warm own; do i=$((i + 1)); t $k $i; done
for k in own warm own warm; do i=$((i + 1)); t $k $i serial=3; done
