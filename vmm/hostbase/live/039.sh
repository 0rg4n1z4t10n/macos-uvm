# 036 again with the branch's own code: a shared folder outside /Volumes on the host's files. The system disk, 24 GB and more, becomes writable while the VM runs.
# New since then: catalog nodes beyond one list and an empty tree of extended attributes in the volume (hostfs.c). No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
unset NET; build || exit 1; mkdir -p log two three; echo from-the-mac > two/a; rm -f two/b three/c
for f in full small; do FILES=$f "$H/hostbase.sh" map 2>&1 | tail -1; done
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
export LIMIT=60 SHARES="two=$PWD/two
three=$PWD/three:ro"
i=/usr/local/uvm/uvm-init
for t in live-w3 small-w1 small-w2; do boot $t ${t%%-*} | grep ROW | cut -c1-60
  guest $t "time $i writable /src /opt/ro /usr/local/tool; mount_virtiofs two /src && mount_virtiofs three /opt/ro; mount | grep -v tmpfs; df -h / | tail -1
    cat /src/a; echo from-the-guest > /src/b; echo no > /opt/ro/c; echo mine > /usr/local/tool/x; dd if=/dev/zero of=/usr/local/tool/big bs=1m count=300 2>&1 | tail -1; cat /usr/local/tool/x; ls -d /.hotfiles* 2>&1" 2>&1 | grep -v "^$\|user\|sys" | tee $t.txt | cut -c1-160
  check "$t: a shared folder at /src, both ways" 'grep -q from-the-mac $t.txt && grep -q from-the-guest two/b'; check "$t: :ro at /opt/ro" '[ ! -e three/c ]'
  check "$t: files in /usr/local" 'grep -q "^mine" $t.txt'; ls -ls vm-$t/disk.writes; grep -a "panic" "vm-$t/serial.log"; down $t; rm -rf "vm-$t/disk.writes" two/b; done
