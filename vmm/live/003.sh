#now
# State of the VM while another script runs.
ls -la vm; ps -axo pid,etime,command | grep -E "uvm-vmm|hdiutil|diskutil|mkfile|ts.py" | grep -v grep
python3 "$GITHUB_WORKSPACE/vmm/ci/milestones.py" vm/serial.log
grep -a "UVM-\|com.github.uvm" vm/serial.log | cut -c1-220 | head -40
tail -40 vm/serial.log | cut -c1-220
tail -10 vm/vmm.err
