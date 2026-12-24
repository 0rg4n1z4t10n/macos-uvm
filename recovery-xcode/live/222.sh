#now
cd "$OUT"; python3 "$VMM/ci/milestones.py" vm/serial.log | grep -v " - *$"; tail -6 vm/serial.log | cut -c1-200; tail -2 vm/vmm.err; date
