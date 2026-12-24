#now
# The network card named by our own process with an entitlement of ours: which one macOS lets an ad hoc program have, then VM start to an address, a name lookup and an answered request, against naming through configd.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
for i in $(seq 40); do grep -q "== with a ping\|^\[exit" log/123.log && break; sleep 3; done
pkill -f "$OUT/cmd-123.sh"; pkill -f chanbench; down
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
export UNCOMPRESS=System/Library/dyld
cp "$GITHUB_WORKSPACE/vmm/guest/build/uvm-net" uvm-net-plain
[ -f rec-dyld.cdr ] && boot dyld entitlements || image dyld
good=""
for key in uvm.test com.github.uvm.networking.interface-name.client com.apple.security.cs.allow-jit com.apple.security.network.client com.apple.security.uvm-names-network-interfaces com.apple.uvm-test; do
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>%s</key><true/></dict></plist>' "$key" > ent.plist
  cp "$GITHUB_WORKSPACE/vmm/guest/build/lookup" ent-lookup; codesign -f -s - --entitlements ent.plist ent-lookup 2>/dev/null
  uc put ent-lookup /tmp/ent-lookup; uc exec -- /bin/chmod 755 /tmp/ent-lookup; uc exec --timeout 20 -- /tmp/ent-lookup localhost > ent.out 2>&1; r=$?; echo "entitlement $key: exit $r, $(head -c 80 ent.out | tr '\n' ' ')"; uc exec -- /bin/rm /tmp/ent-lookup; [ $r = 0 ] && good=${good:-$key}
done
echo "using: $good"; [ -n "$good" ] || exit 1
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>%s</key><true/></dict></plist>' "$good" > ent.plist
codesign -f -s - --entitlements ent.plist "$GITHUB_WORKSPACE/vmm/guest/build/uvm-net"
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
for k in own configd configd own own configd; do i=$((i + 1)); t $k $i; done
