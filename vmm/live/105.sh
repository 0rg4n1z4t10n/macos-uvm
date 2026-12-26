# Which recovery files are stored compressed, how big they are unpacked, and how to grow the disk image; then the network again.
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
B="$GITHUB_WORKSPACE/vmm/ci"
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
( "$B/agenttrial.sh" uvm-net REBUILD=1 BOOT_TIMEOUT=100 BOOT_ARGS="serial=3 amfi_get_out_of_my_way=1"
  grep -a -E "UVM-|uvm-agent|net:|dns:|killed|uvm-net" vm/serial.log | cut -c1-200 | head -20
  sleep 2; uc exec -- /bin/sh -c 'ifconfig en0; netstat -rn -f inet; cat /etc/resolv.conf; /usr/local/uvm/lookup -p 20 localhost github.com nosuchname.invalid'
  uc exec -- /bin/sh -c 'curl -sS -m 15 -o /dev/null -w "%{http_code} dns %{time_namelookup} all %{time_total}\n" https://github.com'
  uc exec -- /bin/sh -c 'mount; ls -la /etc/ /var/run /Volumes; ls /dev/cu.*; which md5 dd stty dig host sshd sftp-server; sysctl kern.hostname'
) > log/105-net.txt 2>&1 &
cp vm/BaseSystem.cdr t.cdr; ls -la t.cdr; python3 -c '
d=open("t.cdr","rb").read(1100); print("sector0", d[510:512].hex(), "gpt", d[512:520], "apfs at 0:", d[32:36])'
truncate -s 5g t.cdr
hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage t.cdr
d=$(hdiutil info | awk '/t.cdr/ {f=1} f && /^\/dev\/disk/ {print $1; exit}'); echo "disk $d"
diskutil list "$d"; p=$(diskutil info -plist "$d" | plutil -extract APFSPhysicalStores.0.DeviceIdentifier raw - 2>/dev/null); echo "store $p"
v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}'); echo "volume $v"
time yes | diskutil apfs resizeContainer "${d#/dev/}" 0 2>&1 | tail -5
sudo mkdir -p /tmp/bs; sudo mount -t apfs "/dev/$v" /tmp/bs; df -h /tmp/bs
echo "== dyld"; ls -laO /tmp/bs/System/Library/dyld /tmp/bs/usr/lib/dyld; sudo du -sm /tmp/bs/System/Library/dyld
echo "== compressed files by top folder: count, unpacked MB"
sudo find -x /tmp/bs -type f -flags +compressed -print0 | sudo xargs -0 stat -f '%z %N' | awk '{split($2,a,"/"); k=a[4]"/"a[5]"/"a[6]; n[k]++; s[k]+=$1} END {for (k in n) printf "%8d %8.1f %s\n", n[k], s[k]/1e6, k}' | sort -k2 -rn | head -25
time sudo ditto --nohfsCompression /tmp/bs/System/Library/dyld /tmp/bs/System/Library/dyld.new && sudo ls -laO /tmp/bs/System/Library/dyld.new; df -h /tmp/bs
echo "== launchd"; launchctl plist __TEXT,__config /tmp/bs/sbin/launchd > /tmp/config.txt 2>&1; wc -l /tmp/config.txt
grep -E '^\s+"?[A-Za-z-]+"? = [({]|Program|After|Require|InBase|Allow|libexec|/etc/|bin/' /tmp/config.txt | cut -c1-140 | head -260 > log/105-launchd.txt
strings -a /tmp/bs/sbin/launchd | grep -iE 'USERSPACE_REBOOT|unsecure_cache|launchd_[a-z_]+=?|rc\.server' | sort -u | head -40 >> log/105-launchd.txt
sudo umount /tmp/bs; hdiutil detach "$d"
wait; cat log/105-net.txt
