#now
# What the VMM's memory is: 8.7 GB for a VM of 6.
p=$(pgrep -x uvm-vmm-core | head -1); sudo vmmap -summary "$p" 2>&1 | grep -vE "^ *$" | sed -n '/Physical footprint/p;/REGION TYPE/,$p' | cut -c1-130 | head -45
