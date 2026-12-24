#now
pkill -f cmd-107.sh; pkill -f agenttrial.sh; pkill -f vm-up.sh; "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1; rm -f rec-*.cdr
# With macOS's code signing checks on: our code, loaded into configd, names the network card. Falls back to showing why.
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
B="$GITHUB_WORKSPACE/vmm/ci"; T="$B/agenttrial.sh"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
echo "ROW tag                fw kernel  load1  ready    cmd"
"$T" signed-a REBUILD=1 BOOT_TIMEOUT=100 BOOT_ARGS="serial=3"; sleep 8
grep -a -E "UVM-|uvm-agent|net:|dns:|disks:|AMFI|amfi|killed" vm/serial.log | cut -c1-220 | tail -40
uc exec --timeout 60 -- /bin/sh -c 'ifconfig en0; cat /etc/resolv.conf; curl -sS -m 15 -o /dev/null -w "%{http_code} dns %{time_namelookup} all %{time_total}\n" https://github.com
  mkdir /tmp/m; time /sbin/mount_hfs /dev/disk3s1 /tmp/m
  time DYLD_INSERT_LIBRARIES=/usr/local/uvm/uvm-ifname.dylib /usr/libexec/configd; DYLD_INSERT_LIBRARIES=/usr/local/uvm/uvm-ifname.dylib DYLD_PRINT_LIBRARIES=1 /usr/libexec/configd 2>&1 | head -5
  cp /bin/ls /tmp/ls; printf "\0" | dd of=/tmp/ls bs=1 seek=16500 conv=notrunc 2>/dev/null; /tmp/ls /; echo "changed ls: $?"'
uc exec -- /bin/sh -c 'cat /var/run/uvm-disks.txt; mount | grep Volumes'
uc exec --timeout 90 -- /bin/sh -c 'for q in "A ghcr.io" "AAAA ghcr.io" "A api.github.com" "AAAA api.github.com" "A apple.com" "AAAA apple.com"; do echo "== $q"; dig @192.168.65.1 +tries=1 +time=12 $q | grep -E "Query time|status:|timed out|	IN	"; done; /usr/local/uvm/lookup codeload.github.com raw.githubusercontent.com 2>&1 | grep "^getaddrinfo "'
echo "== who else has the entitlement"
hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage vm/BaseSystem.cdr > /tmp/att; d=$(awk 'NR==1 {print $1}' /tmp/att)
v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}'); sudo mkdir -p /tmp/bs; sudo mount -t apfs -o rdonly "/dev/$v" /tmp/bs
sudo grep -rla "com.apple.networking.ionetworkstack.user-client" /tmp/bs/usr/libexec /tmp/bs/usr/sbin /tmp/bs/sbin /tmp/bs/usr/bin /tmp/bs/bin 2>/dev/null
sudo umount /tmp/bs; hdiutil detach "$d" > /dev/null
