# A shared folder outside /Volumes on the host's files (uvm-init writable, from the KVM thread): the system disk, 24 GB and more, becomes writable while the VM runs.
# The runner layers branch with vmm/hostbase/uvm/writable-to-try.patch (services: for from: host, room in the volume, writable.c, writes=). No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
unset NET; rm -rf w-src; git init -q w-src; cd w-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$(cat "$H/uvm/onto")" && git checkout -q FETCH_HEAD && git apply "$H/uvm/writable-to-try.patch" || exit 1
W=$PWD B=$W/vmm/ci H=$W/vmm/hostbase; build || exit 1; cd ..; mkdir -p log two three; echo from-the-mac > two/a; rm -f two/b three/c
for f in full small; do FILES=$f "$H/hostbase.sh" map 2>&1 | tail -1; done
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
live() { "$H/hostbase.sh" live "$VMDIR"; }
small() { FILES=small "$H/hostbase.sh" live "$VMDIR"; }
export LIMIT=60 SHARES="two=$PWD/two
three=$PWD/three:ro"
i=/usr/local/uvm/uvm-init
for t in live-w1 small-w1 live-w2; do boot $t ${t%%-*} | grep ROW | cut -c1-60
  guest $t "time $i writable /src /opt/ro /usr/local/tool; mount_virtiofs two /src && mount_virtiofs three /opt/ro; mount | grep -v tmpfs; df -h / | tail -1
    cat /src/a; echo from-the-guest > /src/b; echo no > /opt/ro/c; echo mine > /usr/local/tool/x; dd if=/dev/zero of=/usr/local/tool/big bs=1m count=300 2>&1 | tail -1; cat /usr/local/tool/x; ls -d /.hotfiles* 2>&1" 2>&1 | grep -v "^$\|user\|sys" | tee $t.txt | cut -c1-160
  check "$t: a shared folder at /src, both ways" 'grep -q from-the-mac $t.txt && grep -q from-the-guest two/b'; check "$t: :ro at /opt/ro" '[ ! -e three/c ]'
  check "$t: files in /usr/local" 'grep -q "^mine" $t.txt'; ls -ls vm-$t/disk.writes; grep -a "panic" "vm-$t/serial.log"; down $t; rm -rf "vm-$t/disk.writes" two/b; done
