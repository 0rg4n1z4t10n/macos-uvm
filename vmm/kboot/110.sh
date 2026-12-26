# Why 108's SECURE starts didn't answer: SECURE with four SIP settings (UVM_VMM_CSR 0 all on, 0x2 changed system files allowed,
# 0x800 unsealed root allowed, 0x802 both), kernel messages on the serial line, the end of each kept; then a default start beside.
# The changed program's status: 137 is a kill by the code signing checks, 139 its changed code crashing.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
guard
"$B/get-basesystem.sh"
SECURE=1 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; ls base/secure-base || { tail -20 mkbase.log; exit 1; }
export NET=1 LIMIT=70
cat > checks.sh <<'C'
csrutil status 2>&1 | head -1; sysctl -n kern.bootargs
for i in $(seq 60); do c=$(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}' https://github.com 2>&1) && break; sleep 0.5; done; echo "web after $i tries: $c"
ifconfig en0 2>&1 | awk '/inet /{print "en0", $2}'; ps ax -o comm= | grep -E 'launchd|configd|mDNSResponder|amfid|trustd|uvm' | sort | uniq -c | tr '\n' ' '; echo
cp /bin/echo /private/tmp/e && perl -e 'open F, "+<", $ARGV[0] or die; binmode F; read F, $h, 8; ($m, $n) = unpack("NN", $h); $o = 0;
  if ($m == 0xcafebabe) { for (1 .. $n) { read F, $a, 20; ($ct, $st, $off) = unpack("NNN", $a); $o = $off if $ct == 0x01000007 } }
  $o += 0x1040; seek F, $o, 0; read F, $b, 1; seek F, $o, 0; print F chr(ord($b) ^ 0xff)' /private/tmp/e
/private/tmp/e "changed program ran"; echo "changed program status $?"
C
for k in c0 c2 c800 c802 d1; do
  guard
  case $k in c*) s=1 csr=0x${k#c};; *) s= csr=;; esac
  [ "$k" = c0 ] && csr=0
  UVM_VMM_SECURE=$s UVM_VMM_CSR=$csr BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=1024 lq_nslots=2" boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
  if [ -s "vm-$k/ready.json" ]; then guest "$k" "$(cat checks.sh)" 2>&1 | sed "s/^/GUEST $k /"
  else echo "SERIAL $k, $(wc -l < "vm-$k/serial.log") lines:"; grep -aE "panic|UVM-PID1|launchd|AMFI|Sandbox|dyld|shared.cache|shared_region|code.sign|CODE SIGN|killed|denied|csr|SIP" "vm-$k/serial.log" | tail -25 | cut -c1-200; tail -8 "vm-$k/serial.log" | cut -c1-200; fi
  down "$k"
done
