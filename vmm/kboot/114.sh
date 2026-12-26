# SECURE now with SIP 0x2 (110: all of SIP refuses our process 1): why the network didn't come up through configd, and two programs
# made here that AMFI has to refuse: one signed ad hoc with an entitlement only Apple may give, one with the hardened runtime and a
# changed byte of code. A default start on the same base beside it, where both run.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
printf 'int main(void) { return 0; }\n' > t.c && cc -O0 -arch x86_64 -o ent t.c && cc -O0 -arch x86_64 -o rt t.c
cat > ent.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.private.security.no-sandbox</key><true/></dict></plist>
P
codesign -f -s - --entitlements ent.plist ent && codesign -f -s - -o runtime rt
off=$(otool -l rt | awk '/sectname __text/ {s = 1} s && /offset/ {print $2; exit}')
perl -e 'open F, "+<", $ARGV[0] or die; binmode F; seek F, $ARGV[1], 0; read F, $b, 1; seek F, $ARGV[1], 0; print F chr(ord($b) ^ 0x01)' rt "$off"
codesign -v rt 2>&1 | tail -1; codesign -d --entitlements - ent 2>&1 | grep -c no-sandbox
guard
"$B/get-basesystem.sh"
SECURE=1 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; ls base/secure-base || { tail -20 mkbase.log; exit 1; }
export NET=1 LIMIT=70
cat > checks.sh <<'C'
csrutil status 2>&1 | head -1; sysctl -n kern.bootargs
for i in $(seq 40); do c=$(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}' https://github.com 2>&1) && break; sleep 0.5; done; echo "web after $i tries: $c"
ifconfig -a | grep -E '^[a-z]|inet ' | tr '\n' ' '; echo
ls -la /Library/Preferences/SystemConfiguration/ 2>&1 | tail -n +2 | awk '{print $NF}' | tr '\n' ' '; echo
scutil --nwi 2>&1 | head -12 | tr '\n' ' '; echo
echo 'list' | scutil 2>&1 | grep -E 'Network|Setup' | head -15 | tr '\n' ' '; echo
cat /etc/resolv.conf 2>&1 | head -3 | tr '\n' ' '; echo
for p in ent rt; do /private/tmp/$p; echo "$p status $?"; done
C
for k in s1 d1; do
  guard
  case $k in s*) s=1;; *) s=;; esac
  if [ -n "$s" ]; then export UVM_VMM_SECURE=1; else unset UVM_VMM_SECURE; fi
  BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=1024 lq_nslots=2" boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
  if [ -s "vm-$k/ready.json" ]; then
    for p in ent rt; do sudo python3 "$B/uvmctl.py" --vsock "vm-$k" put -m 755 $p /private/tmp/$p; done
    guest "$k" "$(cat checks.sh)" 2>&1 | sed "s/^/GUEST $k /"
    grep -aE "AMFI|Code Signature|CODE SIGN|killed|ent\b|/private/tmp" "vm-$k/serial.log" | tail -12 | cut -c1-200 | sed "s/^/SERIAL $k /"
  else echo "SERIAL $k:"; grep -aE "panic|AMFI|launchd" "vm-$k/serial.log" | tail -12 | cut -c1-200; fi
  down "$k"
done
