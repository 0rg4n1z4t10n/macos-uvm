# Process 1 with and without dyld, in turn, up to a web answer; with the DNS packets on the host's side, as one boot of 157 waited 30 s for its first answer.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS="System/Library/dyld usr/lib/dyld" KCBOOT=1
[ -f rec-dynamic.cdr ] || image dynamic PID1=uvm-init NETKEY=$KEY BOOT_ARGS=serial=0
image static NETKEY=$KEY BOOT_ARGS=serial=0
seen() {
  down; rm -f vm/t0; for w in $(seq 50); do ifconfig bridge100 > /dev/null 2>&1 || break; sleep 0.2; done
  (until [ -s vm/t0 ] && ifconfig bridge100 > /dev/null 2>&1; do sleep 0.1; done; exec sudo tcpdump -l -n -tt -i bridge100 "port 53 or port 67 or arp" > "log/dns-$2.txt" 2> log/tcpdump.err) & local c=$!
  web "$@"; sudo pkill -INT tcpdump; tail -1 log/tcpdump.err
  echo "  first packets after the start: $(python3 -c 'import sys; t0 = float(open("vm/t0").read()); print(" | ".join("%.2f %s" % (float(l.split()[0]) - t0, " ".join(l.split()[2:9])[:70]) for l in list(open(sys.argv[1]))[:14]))' "log/dns-$2.txt")"
}
for i in 6 7 8 9; do seen dynamic dynamic-$i PID1=uvm-init; seen static static-$i; done
