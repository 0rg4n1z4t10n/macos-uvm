#now
ls -la vm vm/fb | tail -15; grep -v "uvm-vmm: vcpu\|ahci slot\|fbuf: BAR" vm/vmm.err | tail -20 | cut -c1-200
pkill -f cmd-4.sh; pkill -f "printf"; true
