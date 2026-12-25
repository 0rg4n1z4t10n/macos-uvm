# 006 again without the listing's requests: the end of 005's last VM, and what its driver says.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"
r() { grep -a "fs request" vm-$1/vmm.err | sed 's/uvm-vmm: fs request//' | grep -v "^ 17 "; }
echo "=== large writes in v1"; r v1 > t.txt; awk '/w131072/ {on = 1} /"f"/ {on = 0} on' t.txt > u.txt; head -40 u.txt
echo "=== two names in v1"; awk '/ "f"/ {on = 1} / "d"/ {on = 0} on' t.txt > u.txt; head -50 u.txt
echo "=== v5, the host's changes"; r v5 > t.txt; tail -75 t.txt
for kc in /System/Library/KernelCollections/*.kc; do echo "== $kc"; strings -a "$kc" > s.txt; grep -iE "virtiofs|virtio_fs|fuse_|vtfs" s.txt | sort -u > u.txt; wc -l < u.txt; grep -v "^__Z" u.txt | cut -c1-160 | head -120; done
