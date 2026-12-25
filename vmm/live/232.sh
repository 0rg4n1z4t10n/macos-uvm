# How _vm_shared_region_lookup sets enforcement on the shared region's map, which is inlined there.
K=/System/Library/Kernels/kernel; at() { xcrun nm $K 2> /dev/null | grep -E " [Tt] $1\$" | cut -d' ' -f1; }
xcrun nm -n $K 2> /dev/null | grep -A1 " _vm_shared_region_lookup$"; b=$(xcrun nm -n $K 2> /dev/null | grep -A1 " _vm_shared_region_lookup$" | cut -d' ' -f1 | tail -1); a=$(at _vm_shared_region_lookup); p=$(at _pmap_set_vm_map_cs_enforced)
xcrun objdump -d --start-address=0x$a --stop-address=0x$b $K > lookup.txt; wc -l < lookup.txt; grep -n -B14 -A3 "$p\|pmap_set_vm_map_cs" lookup.txt | cut -c1-120 | head -50; echo ==; grep -n -A8 "0x4000," lookup.txt | cut -c1-120 | head -40
xcrun objdump -d --start-address=0x$p $K | head -24 | tail -18 | cut -c1-100
