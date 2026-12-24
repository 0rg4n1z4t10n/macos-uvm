# Times: host's kernel and files as the VM runs, against recovery's; the network; then an image made from the
# host's files (small), started twice. Eight starts in this session with 002's three.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
recovery() { NETKEY=$KEY "$B/direct-boot.sh" rec.cdr "$VMDIR"; }
live() { NETKEY=$KEY "$H/hostbase.sh" live "$VMDIR"; }
image() { NETKEY=$KEY "$H/hostbase.sh" boot small "$VMDIR"; }
boot live-1 live
guest live-1 'cat /var/run/uvm-init.txt; for c in "perl -e 1" "/usr/bin/plutil -help" "/usr/bin/swift --version" "/usr/bin/curl -V" "/usr/bin/python3 -V"; do $c > /dev/null 2>&1; echo "$c: $?"; done'
du -sh ~/Library/Caches/macos-uvm; down live-1
boot rec-1 recovery; down rec-1
boot live-2 live; down live-2
"$H/hostbase.sh" image small; ls -l small; head -c 600 small/image.json
( time zstd -q -3 -T0 -f small/disk.img -o small.zst ) 2>&1 | grep real; ls -l small.zst; rm -f small.zst
boot image-1 image; guest image-1 'sw_vers; mount; df -m /'; down image-1
boot image-2 image; down image-2
