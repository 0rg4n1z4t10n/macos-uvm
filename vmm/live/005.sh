#now
ps -axo pid,ppid,etime,stat,command | grep -E "uvm-vmm|sleep 100000|ts.py|cmd-|printf" | grep -v grep
lsof vm/stdin 2>&1 | head
