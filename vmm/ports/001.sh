# A macOS guest with two folders of the host (one read-only) and published ports: does Apple's driver take our virtio-fs, does
# mount_virtiofs work, do both sides see the same, and does a server in the guest answer on the host?
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" && cc -O2 -arch x86_64 -o tool "$W/vmm/kvm/linuxguest/tool.c" || exit 1
sw_vers | tr '\n' ' '; echo
perl -e 'alarm shift; exec @ARGV' 400 "$W/vmm/hv/tests/mac.sh" 2>&1 | grep -v "^virtio-fs:\|^vtsock:\|^vsock:\|^uvm-vmm:" | tail -120
guard
"$B/get-basesystem.sh"
WARMLIST=0 "$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80; [ -f base/disk.img ] || { tail -20 mkbase.log; exit 1; }
VMM_CORE=/usr/bin/true FOREGROUND=1 "$B/direct-boot.sh" base/disk.img vm-prep > /dev/null 2>&1
rm -rf share marked; mkdir -p share/from-host/sub marked; echo host > marked/marker; ln -s "$PWD/marked" share/etc-link
for i in $(seq 40); do head -c $((i * i * 97)) /dev/urandom > share/from-host/$i; done
cp share/from-host/40 "share/from-host/sub/a name with spaces"; echo "Grüße" > "share/from-host/Größe"
xattr -w user.test hello share/from-host/1
tree_sum() { (cd "$1" && find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort | shasum -a 256 | cut -c1-64); }
want=$(tree_sum share/from-host); echo "host's tree $want"
export SHARES="share=$PWD/share
look=$PWD/share:ro" PORTS="127.0.0.1:8080:80 0:81 0:82" UVM_VMM_FS_TRACE=1
k=a; boot $k "$B/uvm-start" base/disk.img vm-$k
grep -a "port .*->" vm-$k/vmm.err
[ -s vm-$k/ready.json ] || { tail -30 vm-$k/vmm.err; exit 1; }
cat > look.sh <<'C'
ls -l /sbin/mount_virtiofs /sbin/mount_9p
ioreg -rc AppleVirtIOFS -l | grep -vE '"IOProbeScore|"IOProviderClass|"IOMatch' | head -30
ioreg -rn IOPCIDevice -d1 | grep -E 'compatible|IOName' | head -4
ioreg -l | grep -iE 'virtio' | cut -c1-140 | head -30
mkdir -p /private/tmp/s /private/tmp/l
/sbin/mount_virtiofs share /private/tmp/s; echo "mount rw: $?"
/sbin/mount_virtiofs -r look /private/tmp/l; echo "mount ro: $?"
mount | grep -i virtio
ls -la /private/tmp/s /private/tmp/s/from-host | head -20
C
guest $k "$(cat look.sh)" 2>&1 | sed 's/^/GUEST /'
grep -a "fs request" vm-$k/vmm.err | head -60
grep -a -i "virtio\|fuse" vm-$k/serial.log | tail -20
