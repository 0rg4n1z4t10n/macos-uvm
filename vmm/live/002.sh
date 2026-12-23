#now
# State of the VM while 001 runs.
ls -la vm; ps -axo pid,etime,command | grep -E "uvm-vmm|hdiutil|diskutil|mkfile|ts.py" | grep -v grep
python3 "$GITHUB_WORKSPACE/vmm/ci/milestones.py" vm/serial.log
tail -60 vm/serial.log | cut -c1-220
grep -a "UVM-\|uvm.init\|com.github.uvm" vm/serial.log | cut -c1-220 | head -40
tail -20 vm/vmm.err
