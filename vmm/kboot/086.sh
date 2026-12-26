# After 085, the same session: one normal start with this branch's newer VMM, whose exit dump at the first command also
# shows which local APIC registers and which CMOS bytes the guest uses, and the VMX controls the host allows (UVM_VMM_CAPS).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"
git -C "$W" fetch -q origin claude/project-thread-zzi2w0 && git -C "$W" checkout -q FETCH_HEAD -- vmm/hv vmm/tools/uvm-start.c vmm/ci/direct-boot.sh
git -C "$W" log -1 --format='VMM from %h %s' FETCH_HEAD | cut -c1-100
build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
export NETKEY=$KEY NET=1
guard
UVM_VMM_CAPS=1 boot detail "$B/uvm-start" base/disk.img vm-detail
if [ -s vm-detail/ready.json ]; then
  sudo pkill -INFO -x uvm-vmm-core; sleep 1
  grep -a "^uvm-vmm: vmx\|^uvm-vmm: vcpu" vm-detail/vmm.err | tee log/exits-detail.txt | grep -a "vmx\|exits=\|local apic\|cmos" | cut -c1-600
fi
down detail
