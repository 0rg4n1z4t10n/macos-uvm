# The KVM thread's fewer calls into Hypervisor.framework per exit (051db00 + 53d0fad): five direct boots
# without, five with, interleaved, same image and settings as 047.
cd "$OUT"
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
K=com.apple.security.uvm-names-network-interfaces
use() { "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1; cp -p "$OUT/core-$1" "$GITHUB_WORKSPACE/vmm/hv/build/uvm-vmm-core"; }
for i in 1 2 3 4 5; do
  for v in before after; do use $v; boot quiet $v-$i KCBOOT=1 BOOT_ARGS="serial=0" NETKEY=$K; done
done
use after
