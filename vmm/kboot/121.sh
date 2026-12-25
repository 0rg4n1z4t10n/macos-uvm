# On macOS 15 (117 found no start on macOS 26 with today's VMM, with or without the new patches): a SECURE start with NETKEY kept,
# a web answer, and a program that runs vmcall gets SIGILL (status 132) while the VM goes on; then the same vmcall in a default start.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
guard
"$B/get-basesystem.sh"
export NETKEY=$KEY NET=1 LIMIT=70
printf 'int main(void) { __asm__ volatile("vmcall"); return 0; }\n' > vmcall.c && cc -O0 -arch x86_64 -o vmcall vmcall.c
SECURE=1 WARMLIST=0 "$B/mkbase.sh" sbase > smkbase.log 2>&1; grep -a "made in" smkbase.log | cut -c1-80; ls sbase/secure-base || { tail -20 smkbase.log; exit 1; }
cat > netcheck.sh <<'C'
for i in $(seq 40); do c=$(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}' https://github.com 2>&1) && break; sleep 0.5; done; echo "web after $i tries: $c"; sysctl -n kern.bootargs; ifconfig -a | grep -E '^[a-z]|inet ' | tr '\n' ' '; echo
ioreg -rc IONetworkInterface -d1 2>&1 | grep -E '"BSD Name"|IOInterfaceNamePrefix|IOInterfaceUnit|IOInterfaceNamed|\+-o' | head -12
ioreg -rc IOEthernetController -d1 2>&1 | grep -E '\+-o|IOMACAddress' | head -6
launchctl print system/com.apple.configd 2>&1 | grep -E '^\s*(state|pid|last exit code|runs) ' | tr '\n' ' '; echo
log show --last 3m --style compact --predicate 'process == "configd"' 2>&1 | grep -viE 'subsystem: com.apple.defaults' | tail -30 | cut -c1-200
C
for k in s1 d1; do
  guard
  if [ $k = s1 ]; then export UVM_VMM_SECURE=1; else unset UVM_VMM_SECURE; fi
  boot "$k" "$B/uvm-start" sbase/disk.img "vm-$k"
  [ -s "vm-$k/ready.json" ] && guest "$k" "$(cat netcheck.sh)" 2>&1 | sed "s/^/GUEST $k /"
  sudo python3 "$B/uvmctl.py" --vsock "vm-$k" put -m 755 vmcall /private/tmp/vmcall
  guest "$k" '/private/tmp/vmcall; echo "vmcall status $?"; echo still here' 2>&1 | sed "s/^/GUEST $k /"
  grep -aE "panic|AMFI" "vm-$k/serial.log" | tail -6 | cut -c1-200 | sed "s/^/SERIAL $k /"
  down "$k"
done
