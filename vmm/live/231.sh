#now
# Who calls vm_map_cs_enforcement_set with a fixed 1, and where the shared region is made: a few instructions around each call.
K=/System/Library/Kernels/kernel; xcrun nm $K 2> /dev/null | grep -E " _vm_shared_region_(create|lookup|get|enter)| _vm_map_cs_enforcement_set| _pmap_set_vm_map_cs_enforced"
xcrun objdump --macho -d --no-show-raw-insn $K 2> /dev/null | awk '/^_[A-Za-z0-9_.]+:$/ {f = $0} {l[NR % 9] = $0} /_vm_map_cs_enforcement_set$/ && /call|jmp/ {print "== " f; for (i = 1; i <= 9; i++) print l[(NR + i) % 9]}' | cut -c1-110 | head -90
