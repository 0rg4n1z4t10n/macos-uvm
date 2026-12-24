#now
cd "$OUT"; pkill -f cmd-252; grep -v "ahci\|fbuf\|vtnet" vm/vmm.err | tail -30 | cut -c1-250
sudo sample uvm-vmm-core 3 -file /tmp/s.txt > /dev/null 2>&1; grep -E "^ +[0-9]+ Thread|hv_vcpu_run|vlapic|inout|emulate|pause|svm|vmx" /tmp/s.txt | sed 's/  (in .*//' | cut -c1-120 | head -70
grep -A40 "Sort by top of stack" /tmp/s.txt | head -40 | cut -c1-120
