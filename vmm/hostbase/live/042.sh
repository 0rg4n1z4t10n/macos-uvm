# mount_virtiofs in the small base (base-spec.sh), a shared folder at /src and :ro at /opt/ro. Two starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; unset NET; mkdir -p log two three; echo from-the-mac > two/a; rm -f two/b three/c
ls -ld /sbin/mount_virtiofs /System/Library/Filesystems/*[vV]irt*; FILES=small "$H/hostbase.sh" map 2>&1 | tail -1; FILES=small "$H/hostbase.sh" recipe small | cut -c1-250
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
export LIMIT=60 SHARES="two=$PWD/two
three=$PWD/three:ro"
for t in small-w3 small-w4; do boot $t small | grep ROW | cut -c1-60
  guest $t "/usr/local/uvm/uvm-init writable /src /opt/ro; time mount_virtiofs two /src && mount_virtiofs three /opt/ro; mount | grep virtio; cat /src/a; echo from-the-guest > /src/b; echo no > /opt/ro/c" 2>&1 | grep -v "^$\|user\|sys" | tee $t.txt | cut -c1-160
  if grep -q from-the-mac $t.txt && grep -q from-the-guest two/b && [ ! -e three/c ]; then echo "PASS: $t"; else echo "FAIL: $t"; fi; down $t; rm -f two/b; done
