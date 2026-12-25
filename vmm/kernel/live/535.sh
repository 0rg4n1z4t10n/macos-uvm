# What a first use of memory costs on this Mac: a program without a VM, then the smallest possible guest, with plain memory
# and with 2 MB pages of the host that are 1 MB off in the guest's memory (512 small entries at one exit). No large entries yet.
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvbench "$T/hvbench.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvbench || exit 1
sysctl hw.model hw.memsize hw.ncpu kern.hv_vmm_present kern.hv vm.user_wire_limit vm.global_user_wire_limit vm.global_no_user_wire_amount 2>&1; csrutil status; memory_pressure -Q | tail -1
step() { echo; echo "== $(date -u +%T) hvbench $*"; ./hvbench -t 60 "$@"; sleep 12; }
step -m 1024 host
step -m 256 -b valloc -r run mem
step -m 32 -b superpage-4K -r run mem
step -m 256 -b superpage-4K -r run mem
step -m 1024 -b superpage-4K -r run mem
step -m 256 -b valloc -r run mem
