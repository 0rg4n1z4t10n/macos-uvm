# What macOS asks for when a file changed on the host, from 005's last VMs, and which answers its driver knows.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"
grep -a "fs init" vm-v1/vmm.err
for k in v4 v5; do
  echo "=== $k, from the first request for h"; grep -a "fs request" vm-$k/vmm.err | sed 's/uvm-vmm: fs request//' | grep -v "^ 17 " > t.txt
  awk '/"h"/ {on = 1} on' t.txt | head -60
done
echo "=== large writes in v1"; grep -a "fs request" vm-v1/vmm.err | sed 's/uvm-vmm: fs request//' | grep -v "^ 17 " | awk '/w262144/ {on = 1} /"f"/ {exit} on' | head -30
echo "=== two names in v1"; grep -a "fs request" vm-v1/vmm.err | sed 's/uvm-vmm: fs request//' | grep -v "^ 17 " | awk '/ "f"/ {on = 1} / "d"/ {exit} on' | head -60
find /System/Library/Extensions /System/Library/Filesystems -maxdepth 4 -iname "*virtio*" | head -20
f=$(find /System/Library/Extensions -path "*VirtIOFS*" -type f -perm +111 | head -1); echo "driver: $f"; [ -n "$f" ] || exit 0
nm "$f" 2> /dev/null | awk '{print $NF}' | c++filt | grep -v "^_ZTV" | head -250
strings -a "$f" | grep -iE "fuse|cache|inval|notif|stale|debug|dax" | head -80
