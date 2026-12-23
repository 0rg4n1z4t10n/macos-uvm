#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; pkill -f cmd-112.sh; sleep 1
cat > a.sh <<'S'
diskutil list | grep -vE "^$" | head -40; ls -la /System/Library/Filesystems/apfs.fs/Contents/Resources/ | head -20
for v in disk4s1 disk1s1; do diskutil info $v | grep -E "Volume Name|Mounted|Mount Point|Type" ; done
mount_apfs -o noatime /dev/disk4s1 /uvm; echo "mount rc $?"; mount | grep uvm
S
vmsh -t 60 - < a.sh
vmsh -t 60 'ifconfig -l; ioreg -lw0 -c IOPCIDevice 2>/dev/null | grep -A3 "pci1af4" | grep -oE "pci1af4[^ ]*|IOPCIMatched[^,]*|\"IOName\"[^,]*" | head; ioreg -r -c AppleVirtIOPCITransport -w0 | head -12 | cut -c1-200; ioreg -w0 | grep -iE "virtio|en[0-9]" | cut -c1-150 | head'
grep -a "vtnet\|virtio" vm/vmm.err | sort | uniq -c | head -5
