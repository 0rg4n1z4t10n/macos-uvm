#!/bin/bash
# Mac check of `uvm run --secure` and `secure: true` with the installed PKG on an Intel Mac (macOS 15):
# a normal image is refused with --secure before any VM starts; a `secure: true` image gets a base of its own
# (secure-base, Apple's signature on the recovery image checked) and starts with the checks on: SIP on but for
# system files, AMFI deciding (a program with one changed byte refused, while it runs in a default start),
# amfid under Apple's launchd. NET=1 adds a web answer under the checks (the VMM then runs through sudo, without a password).
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
store="${UVM_HOME:-$HOME/Library/Application Support/macos-uvm}"
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
uvm --version

cat > checks.sh <<'C'
echo "pid1 $(ps -p 1 -o comm= 2>&1)"; csrutil status 2>&1 | head -1; echo "bootargs $(sysctl -n kern.bootargs)"
ps ax -o comm= | grep -E 'amfid|trustd|dirhelper|launchd|uvm' | sort | uniq -c | tr '\n' ' '; echo
cp /bin/echo /private/tmp/e && perl -e 'open F, "+<", $ARGV[0] or die; binmode F; read F, $h, 8; ($m, $n) = unpack("NN", $h); $o = 0;
  if ($m == 0xcafebabe) { for (1 .. $n) { read F, $a, 20; ($ct, $st, $off) = unpack("NNN", $a); $o = $off if $ct == 0x01000007 } }
  $o += 0x1040; seek F, $o, 0; read F, $b, 1; seek F, $o, 0; print F chr(ord($b) ^ 0xff); print "changed byte at $o\n"' /private/tmp/e
/private/tmp/e "changed program ran"; echo "changed program status $?"
/bin/echo "unchanged program ran"
if [ -n "${WEB:-}" ]; then
  for i in $(seq 60); do c=$(curl -s -o /dev/null -m 5 -w '%{http_code}' https://github.com 2>&1) && break; sleep 0.5; done; echo "web after $i tries: $c"
fi
C

uvm build -t local/normal-test "$here/examples/recovery" > normal-build.log 2>&1; st=$?
check "normal image builds" '[ $st = 0 ]'
t0=$(date +%s)
out=$(uvm run --rm --secure local/normal-test -- /usr/bin/true 2>&1); st=$?
echo "$out" | tail -3
check "--secure on a normal image is refused before a VM starts (exit $st, $(( $(date +%s) - t0 )) s)" \
  '[ $st = 2 ] && grep -q "no-secure-base" <<< "$out" && [ $(( $(date +%s) - t0 )) -lt 10 ]'
out=$(uvm run --rm local/normal-test -- /bin/sh -c "$(cat checks.sh)" 2>&1); st=$?
echo "$out" | sed 's/^/DEFAULT /' | tail -12
check "a default start still runs the changed program" '[ $st = 0 ] && grep -q "changed program ran" <<< "$out"'

t0=$(date +%s)
uvm build -t local/secure-test "$here/scripts/test-images/secure" > secure-build.log 2>&1; st=$?
tail -5 secure-build.log
check "secure image builds, base included ($(( $(date +%s) - t0 )) s)" '[ $st = 0 ]'
base=$(ls -dt "$store"/cache/bases/*/ 2> /dev/null | head -1)
echo "base: $base"; cat "$base/kernel-origin" 2> /dev/null
check "the secure base has its mark and Apple's signature was checked" \
  '[ -f "$base/secure-base" ] && grep -q "Apple.s signature on its chunklist checked" "$base/kernel-origin"'
uvm inspect local/secure-test 2> /dev/null | grep -i '"secure"'

for run in 1 2; do
  t0=$(date +%s)
  out=$(uvm run --name secure-rt --timing local/secure-test -- /bin/sh -c "$(cat checks.sh)" 2>&1); st=$?
  echo "$out" | sed "s/^/SECURE$run /" | tail -16
  vmm=$(grep -ah "kcboot: UVM_VMM_SECURE\|SECURE=1 on a base" "$store"/instances/secure-rt/logs/last-uvm-start.log 2> /dev/null | head -2)
  echo "$vmm"
  uvm rm secure-rt > /dev/null 2>&1
  check "secure start $run answers ($(( $(date +%s) - t0 )) s)" '[ $st = 0 ] && grep -q "unchanged program ran" <<< "$out"'
done
check "the VMM started with the checks on" 'grep -q "UVM_VMM_SECURE=1: SIP on but for system files" <<< "$vmm"'
check "boot arguments: uvm.launchd=1 and nothing that turns checks off" \
  'grep -q "bootargs .*uvm.launchd=1" <<< "$out" && ! grep -qE "bootargs .*(amfi|cs_enforcement_disable|cs_debug|-no_compat_check)" <<< "$out"'
check "SIP is on (but for system files)" 'grep -qiE "System Integrity Protection status: (enabled|unknown)" <<< "$out"'
check "amfid runs under Apple's launchd" 'grep -q "amfid" <<< "$out"'
check "a program with one changed byte is refused" '! grep -q "changed program ran" <<< "$out" && grep -qE "changed program status (137|9|126)" <<< "$out"'
out=$(uvm run --rm --secure local/secure-test -- /bin/echo secure-flag-ok 2>&1); st=$?
check "--secure on a secure image starts" '[ $st = 0 ] && grep -q secure-flag-ok <<< "$out"'
if [ "${NET:-}" = 1 ]; then
  out=$(NET=1 uvm run --rm local/secure-test -- /bin/sh -c "WEB=1; $(cat checks.sh)" 2>&1); st=$?
  echo "$out" | sed 's/^/NET /' | tail -6
  check "web answer under the checks" '[ $st = 0 ] && grep -q "web after .* tries: 200\|web after .* tries: 301" <<< "$out"'
fi
uvm rmi local/secure-test > /dev/null 2>&1; uvm rmi local/normal-test > /dev/null 2>&1
exit $fail
