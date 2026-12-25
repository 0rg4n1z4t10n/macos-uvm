#!/bin/bash
# Mac check of `uvm run --secure` and `secure: true` with the installed PKG on an Intel Mac (macOS 15):
# a normal image is refused with --secure before any VM starts; a `secure: true` image gets a base of its own
# (secure-base, Apple's signature on the recovery image checked) and starts with the checks on: SIP on but for
# system files, AMFI deciding (a program with one changed byte refused, while it runs in a default start),
# amfid under Apple's launchd.
# Env: NET=1 adds a web answer under the checks (the VMM then runs through sudo, which must not ask for a password).
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
NET=${NET:-0}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
t() { python3 -c 'import time; print(round(time.time() - '"$1"', 1))'; }
now() { python3 -c 'import time; print(time.time())'; }
limit() { local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }
timing() { grep -E "uvm's own preparation|kernel drivers" <<< "$2" | sed "s/^/INFO: $1: /"; }

uvm --version
store="${UVM_HOME:-$HOME/Library/Application Support/macos-uvm}"
cleanup() {
  uvm rm -f secure-rt > /dev/null 2>&1
  uvm rmi local/secure-test > /dev/null 2>&1
  uvm rmi local/normal-test > /dev/null 2>&1
}
trap cleanup EXIT
trap 'exit 130' INT TERM
cleanup

cat > secure-checks.sh <<'C'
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
checks=$(cat secure-checks.sh)

uvm build -t local/normal-test "$here/examples/recovery" > secure-normal-build.log 2>&1; st=$?
[ $st = 0 ] || tail -20 secure-normal-build.log
check "normal image builds" '[ $st = 0 ]'
t0=$(now)
out=$(limit 120 uvm run --rm --secure local/normal-test -- /usr/bin/true 2>&1); st=$?
secs=$(t "$t0")
echo "$out" | tail -3
check "--secure on a normal image is refused before a VM starts (exit $st, $secs s)" \
  '[ $st = 2 ] && grep -q "no-secure-base" <<< "$out" && awk "BEGIN{exit !($secs < 10)}"'
t0=$(now)
out=$(limit 300 uvm run --rm --timing local/normal-test -- /bin/sh -c "$checks" 2>&1); st=$?
echo "$out" | sed 's/^/DEFAULT /' | tail -12
timing "default start" "$out"
check "a default start still runs the changed program ($(t "$t0") s)" '[ $st = 0 ] && grep -q "^changed program ran" <<< "$out"'

t0=$(now)
uvm build -t local/secure-test "$here/scripts/test-images/secure" > secure-build.log 2>&1; st=$?
tail -5 secure-build.log
check "secure image builds, base included ($(t "$t0") s)" '[ $st = 0 ]'
base=
for b in "$store"/cache/bases/*/; do
  grep -Eq '"secure" *: *true' "$b/base.json" 2> /dev/null && base=$b
done
echo "base: ${base:-none}"; [ -n "$base" ] && cat "$base/kernel-origin" 2> /dev/null
check "the secure base has its mark and Apple's signature was checked" \
  '[ -n "$base" ] && [ -f "$base/secure-base" ] && grep -q "Apple.s signature on its chunklist checked" "$base/kernel-origin"'
uvm inspect local/secure-test 2> /dev/null | grep -i '"secure"'

for run in 1 2; do
  t0=$(now)
  out=$(limit 300 uvm run --name secure-rt --timing local/secure-test -- /bin/sh -c "$checks" 2>&1); st=$?
  secs=$(t "$t0")
  echo "$out" | sed "s/^/SECURE$run /" | tail -16
  timing "secure start $run" "$out"
  vmm=$(grep -ahr "kcboot: UVM_VMM_SECURE\|SECURE=1 on a base" "$store/instances/secure-rt/logs" 2> /dev/null | head -2)
  echo "$vmm"
  uvm rm -f secure-rt > /dev/null 2>&1
  check "secure start $run answers ($secs s)" '[ $st = 0 ] && grep -q "^unchanged program ran" <<< "$out"'
done
check "the VMM started with the checks on" 'grep -q "UVM_VMM_SECURE=1: SIP on but for system files" <<< "$vmm"'
check "boot arguments: uvm.launchd=1 and nothing that turns checks off" \
  'grep -q "^bootargs .*uvm.launchd=1" <<< "$out" && ! grep -qE "^bootargs .*(amfi|cs_enforcement_disable|cs_debug|-no_compat_check)" <<< "$out"'
check "SIP is on (but for system files)" 'grep -qiE "System Integrity Protection status: (enabled|unknown)" <<< "$out"'
check "amfid runs under Apple's launchd" 'grep -qw "amfid" <<< "$out"'
check "a program with one changed byte is refused" \
  '! grep -q "^changed program ran" <<< "$out" && grep -qE "^changed program status (137|9|126)$" <<< "$out"'
out=$(limit 300 uvm run --rm --secure local/secure-test -- /bin/echo secure-flag-ok 2>&1); st=$?
check "--secure on a secure image starts" '[ $st = 0 ] && grep -q "^secure-flag-ok" <<< "$out"'
if [ "$NET" = 1 ]; then
  t0=$(now)
  out=$(NET=1 limit 300 uvm run --rm --timing local/secure-test -- /bin/sh -c "WEB=1; $checks" 2>&1); st=$?
  echo "$out" | sed 's/^/NET /' | tail -6
  timing "secure start with the network" "$out"
  check "web answer under the checks ($(t "$t0") s; $(grep -o 'web after .*' <<< "$out"))" \
    '[ $st = 0 ] && grep -qE "^web after [0-9]+ tries: (200|301)$" <<< "$out"'
fi
exit $fail
