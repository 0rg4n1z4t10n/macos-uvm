#now
# Boot progress while 006 runs.
python3 "$GITHUB_WORKSPACE/vmm/ci/milestones.py" vm/serial.log
grep -a "UVM-\|com.github.uvm\|uvm.init" vm/serial.log | cut -c1-220 | head -30
tail -25 vm/serial.log | cut -c1-220; tail -5 vm/vmm.err
