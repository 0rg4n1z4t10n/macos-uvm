# Can macOS's start disk be made writable, and does a folder in / then work as a mount point?
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
for v in vm-h*; do "$B/direct-boot.sh" --stop $v > /dev/null 2>&1; done; gone; h=share/t; mkdir -p $h; unset VMM_CORE
cp -c base/disk.img clone.img; mkdir -p cb; for f in boot.kc boot-uuid; do cp base/$f cb/; done; mv clone.img cb/disk.img; cmp cb/disk.img base/disk.img && echo "clone is equal"
mv base base.0; mv cb base; begin ab; g() { guest ab "$@" 2>&1; }
g "mount | head -8; df -h / /private/tmp; mkdir /src; time mount -uw /; mount | head -1; mkdir /src; ls -ld /src; time mount_virtiofs share /src; ls /src; echo x > /src/fromroot; mkdir -p /usr/local/bin && echo ok > /usr/local/bin/x; cat /usr/local/bin/x; dd if=/dev/zero of=/big bs=1m count=5; df -h /"
ls share; "$B/direct-boot.sh" --stop vm-ab > /dev/null 2>&1; gone; cmp base/disk.img base.0/disk.img | head -1; rm -rf base; mv base.0 base
