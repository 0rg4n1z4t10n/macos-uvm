#now
# How _vm_shared_region_lookup sets enforcement on the shared region's map, inlined there.
K=/System/Library/Kernels/kernel
xcrun objdump --macho -d $K 2> /dev/null | awk '/^_[A-Za-z0-9_.]+:$/ {f = $0} f == "_vm_shared_region_lookup:"' > lookup.txt; wc -l < lookup.txt; grep -n -B16 -A5 "_pmap_set_vm_map_cs_enforced\|cs_enforced" lookup.txt | cut -c1-120 | head -70; grep -n "0x4000," lookup.txt | head
xcrun objdump --macho -d --dis-symname _pmap_set_vm_map_cs_enforced $K | tail -n +4 | cut -c1-100; xcrun objdump --macho -d $K 2> /dev/null | awk '/^_[A-Za-z0-9_.]+:$/ {f = $0} /_pmap_(set|get)_vm_map_cs_enforced$/ {print f, $0}' | cut -c1-150 | head -20
