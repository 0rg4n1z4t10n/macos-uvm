# On macOS 26 (kboot2): the patches for older kernels, 0001 to 0011 of claude/project-thread-iwph1p (112.patch), against today's VMM, kcboot's lines, NETKEY's change and
# starts in turns (115 found them the same on macOS 15); then a SECURE start with NETKEY kept (our net and dns as launchd jobs): a web answer,
# and a program that runs vmcall gets SIGILL (status 132) while the VM goes on.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
rm -rf new && mkdir new && cp -R "$W/vmm" new/ && (cd new && patch -s -p1 < "$W/vmm/kboot/112.patch") && make -C new/vmm/hv -j"$(sysctl -n hw.ncpu)" > make-new.log 2>&1 || { tail -20 make-new.log; exit 1; }
sw_vers | tr '\n' ' '; echo
guard
"$B/get-basesystem.sh"
WARMLIST=0 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
cp base/boot.kc k-old.kc; cp base/boot.kc k-new.kc
python3 "$W/vmm/guest/netkey.py" k-old.kc "$KEY" > netkey-old.txt 2>&1; echo "netkey old: $? $(tail -1 netkey-old.txt)"
python3 new/vmm/guest/netkey.py k-new.kc "$KEY" > netkey-new.txt 2>&1; echo "netkey new: $? $(tail -1 netkey-new.txt)"
cmp -s k-old.kc k-new.kc && echo "netkey: the same collection" || echo "netkey: DIFFERENT collections"
rm -f k-old.kc k-new.kc
export NETKEY=$KEY NET=1
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
for r in 1 2 3; do
  if ((r % 2)); then pair="old new"; else pair="new old"; fi
  for v in $pair; do
    k=$v$r; guard
    case $v in new) core=$PWD/new/vmm/hv/build/uvm-vmm-core;; *) core=;; esac
    VMM_CORE=$core boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
    grep -a "^kcboot:" "vm-$k/vmm.err" | grep -v "prepared kernel\|ready" | sort > "kc-$k.txt"
    VMM_CORE=$core down "$k"
  done
done
for r in 1 2 3; do diff kc-old$r.txt kc-new$r.txt > /dev/null && echo "kcboot lines $r: the same" || { echo "kcboot lines $r differ:"; diff kc-old$r.txt kc-new$r.txt | head -10; }; done
cat kc-old1.txt | cut -c1-150
printf 'int main(void) { __asm__ volatile("vmcall"); return 0; }\n' > vmcall.c && cc -O0 -arch x86_64 -o vmcall vmcall.c
SECURE=1 WARMLIST=0 "$B/mkbase.sh" sbase > smkbase.log 2>&1; grep -a "made in" smkbase.log | cut -c1-80; ls sbase/secure-base || { tail -20 smkbase.log; exit 1; }
cat > netcheck.sh <<'C'
for i in $(seq 40); do c=$(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}' https://github.com 2>&1) && break; sleep 0.5; done; echo "web after $i tries: $c"; sysctl -n kern.bootargs; ifconfig -a | grep -E '^[a-z]|inet ' | tr '\n' ' '; echo
ioreg -rc IONetworkInterface -d1 2>&1 | grep -E '"BSD Name"|IOInterfaceNamePrefix|IOInterfaceUnit|IOInterfaceNamed|\+-o' | head -12
ioreg -rc IOEthernetController -d1 2>&1 | grep -E '\+-o|IOMACAddress' | head -6
launchctl print system/com.apple.configd 2>&1 | grep -E '^\s*(state|pid|last exit code|runs) ' | tr '\n' ' '; echo
log show --last 3m --style compact --predicate 'process == "configd"' 2>&1 | grep -viE 'subsystem: com.apple.defaults' | tail -30 | cut -c1-200
C
export UVM_VMM_SECURE=1
k=s1; guard; boot "$k" "$B/uvm-start" sbase/disk.img "vm-$k"
[ -s "vm-$k/ready.json" ] && guest "$k" "$(cat netcheck.sh)" 2>&1 | sed "s/^/GUEST $k /"
sudo python3 "$B/uvmctl.py" --vsock "vm-$k" put -m 755 vmcall /private/tmp/vmcall
guest "$k" '/private/tmp/vmcall; echo "vmcall status $?"; echo still here' 2>&1 | sed "s/^/GUEST $k /"
grep -aE "configd|InterfaceNamer|IONetwork|en0" "vm-$k/serial.log" | tail -15 | cut -c1-200 | sed "s/^/SERIAL $k /"
down "$k"
