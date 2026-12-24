#now
cd "$OUT"; pkill -f cmd-258; g=$GITHUB_WORKSPACE/recovery-xcode/tools/gsh.py
vm_stat; ( vm_stat 5 > vmstat.txt & p=$!; sleep 85; kill $p ) &
$g -t 80 'sysctl vm.page_free_count kern.memorystatus_level vm.pages; for i in 1 2 3 4; do a=$(date +%s); perl -e "\$x = \"a\" x 100000000; print length(\$x)"; echo " $(( $(date +%s) - a )) s"; done; a=$(date +%s); dd if=/dev/zero of=/dev/null bs=100m count=20 2>&1 | tail -1; ps axo pid,stat,%cpu,time,command | grep AssetCatalogS | grep -v grep | cut -c1-60'
wait; tail -20 vmstat.txt; grep "vcpu1 exits" vm/vmm.err | tail -4 | cut -c1-300
