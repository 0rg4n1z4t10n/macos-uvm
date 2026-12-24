# Sourced by live scripts: image NAME [VAR=VALUE]... makes a boot image and times its first boot as NAME-a;
# boot NAME TAG [VAR=VALUE]... times one more boot of it. Images stay in rec-NAME.cdr.
B="$GITHUB_WORKSPACE/vmm/ci"; T="$B/agenttrial.sh"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
down() { "$B/vm-down.sh" > /dev/null 2>&1; rm -f vm/uvmrec.cdr; }
image() { local k=$1; shift; down; rm -f "rec-$k.cdr"; "$T" "$k-a" REBUILD=1 BOOT_TIMEOUT=100 "$@"; grep -a -E "unpack|No space|Error" vm/vm-up.out; [ -s vm/ready.json ] && ln -f vm/uvmrec.cdr "rec-$k.cdr"; }
boot() { local k=$1 t=$2; shift 2; down; [ -f "rec-$k.cdr" ] || { echo "no image $k"; return; }; ln -f "rec-$k.cdr" vm/uvmrec.cdr; "$T" "$t" BOOT_TIMEOUT=100 "$@"; }
KEY=com.apple.security.uvm-names-network-interfaces
FILES="/System/Library/dyld/dyld_shared_cache_x86_64 /System/Library/dyld/dyld_shared_cache_x86_64.01 /usr/lib/dyld /usr/local/uvm/uvm-init /usr/local/uvm/uvm-net /usr/local/uvm/lookup /usr/bin/true /bin/sh /bin/bash"
[ -f "$GITHUB_WORKSPACE/vmm/guest/build/uvm-init" ] || make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -E "error:|warning:"
# web IMAGE TAG [VAR=VALUE]...: boot, and VM start to a name lookup, a connection and an answered request on the internet.
outside() {
  rm -f vm/ready.json vm/t0; until [ -s vm/ready.json ]; do sleep 0.02; done
  uc exec --timeout 45 -- /usr/local/uvm/lookup -t github.com 2>/dev/null | python3 -c '
import sys, time
got = [(l.strip(), time.time()) for l in iter(sys.stdin.readline, "")]; t0 = float(open("vm/t0").read())
print("NET %-14s %s" % (sys.argv[1], " | ".join("%s %.2f" % (k, t - t0) for k, t in got)))' "$1"
}
web() { local k=$1 t=$2 w; shift 2; down; outside "$t" & w=$!; sleep 0.2
  boot "$k" "$t" NETKEY=$KEY BOOT_ARGS=serial=0 "$@"; [ -s vm/ready.json ] && wait $w || kill $w; }
echo "ROW tag                fw kernel  load1  ready    cmd"
