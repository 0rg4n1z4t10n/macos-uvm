# What our kernel doesn't publish: Apple's kernel has bootstrapPublishPlatformData, which the public source lacks. The registry's
# entries and property names under Apple's kernel and under ours, same drivers, same firmware path, serial=0.
. ./kdkroot.txt; export KDKROOT; K="$GITHUB_WORKSPACE/vmm/kernel"
VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
"$K/mkkc.sh" "$KDKROOT/System/Library/Kernels/kernel" "$K/sets/loaded.txt" kc/apple-loaded.kc > log/mkkc-apple.txt 2>&1
. "$K/direct.sh"
for k in apple serial; do
  down; cp -c rec-dyld.cdr "rec-$k.cdr" && "$K/kc.sh" put "rec-$k.cdr" "$main/kc/$k-loaded.kc" > /dev/null || exit 1
  boot $k "reg-$k-1" BOOT_ARGS=serial=0 FW="$main/bins" OSXKVM="$main/bins/oc" FWNAME=BHYVE-min 2>&1 | grep ROW; sleep 10
  for p in IOService IODeviceTree; do uc exec --timeout 60 -- /usr/sbin/ioreg -lw0 -p $p > "$k-$p.txt"; wc -l "$k-$p.txt"; done
  uc exec -- /usr/sbin/sysctl -a 2> /dev/null | cut -d: -f1 | sort > "$k-sysctl.txt"
done
for p in IOService IODeviceTree; do
  python3 - "apple-$p.txt" "serial-$p.txt" <<'P'
import collections, re, sys
def keys(f):
    c, node = collections.Counter(), "?"
    for l in open(f, errors="replace"):
        m = re.search(r"\+-o (.*?)(@\S+)?  <class (\w+)", l)
        if m: node = "%s <%s>" % (m.group(1), m.group(3)); c[node] += 1; continue
        m = re.match(r'[ |]*"([^"]+)" = ', l)
        if m: c[node + " . " + m.group(1)] += 1
    return c
a, b = keys(sys.argv[1]), keys(sys.argv[2])
for t, x, y in (("only under Apple's kernel", a, b), ("only under ours", b, a)):
    d = sorted(k for k in x if k not in y); print("== %s, %s: %d" % (sys.argv[1], t, len(d))); print("\n".join("  " + k[:150] for k in d[:80]))
P
done
echo "== sysctl names, Apple's (<) and ours (>)"; diff apple-sysctl.txt serial-sysctl.txt | grep '^[<>]' | head -40
"$B/vm-down.sh"
