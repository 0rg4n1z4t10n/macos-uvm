# UVM_VMM_SECURE=1 on a base made with mkbase.sh's SECURE=1: SIP, the network through Apple's launchd, configd and mDNSResponder, a web answer,
# and a program with one changed byte of code refused; one default start on the same base beside it, where that program still runs.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
guard
"$B/get-basesystem.sh"
SECURE=1 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; ls base/secure-base || { tail -20 mkbase.log; exit 1; }
cat base/kernel-origin; grep -c . base/jobs/jobs.txt; grep -v DISABLED base/jobs/jobs.txt | cut -c1-110
export NET=1
cat > checks.sh <<'C'
echo "pid1 $(ps -p 1 -o comm= 2>&1)"; csrutil status 2>&1 | head -1; sysctl -n kern.bootargs
for i in $(seq 60); do c=$(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}' https://github.com 2>&1) && break; sleep 0.5; done; echo "web after $i tries: $c"
ifconfig en0 2>&1 | awk '/inet /{print "en0", $2}'; ps ax -o comm= | grep -E 'configd|mDNSResponder|amfid|trustd|uvm' | sort | uniq -c | tr '\n' ' '; echo
cp /bin/echo /private/tmp/e && perl -e 'open F, "+<", $ARGV[0] or die; binmode F; read F, $h, 8; ($m, $n) = unpack("NN", $h); $o = 0;
  if ($m == 0xcafebabe) { for (1 .. $n) { read F, $a, 20; ($ct, $st, $off) = unpack("NNN", $a); $o = $off if $ct == 0x01000007 } }
  $o += 0x1040; seek F, $o, 0; read F, $b, 1; seek F, $o, 0; print F chr(ord($b) ^ 0xff); print "changed byte at $o\n"' /private/tmp/e
/private/tmp/e "changed program ran"; echo "changed program status $?"
/bin/echo "unchanged program ran"
C
for k in s1 d1 s2; do
  guard
  case $k in s*) s=1;; *) s=;; esac
  UVM_VMM_SECURE=$s boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
  grep -a "kcboot: UVM_VMM_SECURE\|SECURE=1 on a base" "vm-$k"/*.log 2> /dev/null | head -2
  [ -s "vm-$k/ready.json" ] && guest "$k" "$(cat checks.sh)" 2>&1 | sed "s/^/GUEST $k /"
  down "$k"
done
