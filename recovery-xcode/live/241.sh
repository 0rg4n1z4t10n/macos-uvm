#now
cd "$OUT"; grep -a "opendirectoryd\|uvm.init\|ondemand" vm/serial.log | cut -c1-230 | head -40; echo; grep -a "Successfully spawned" vm/serial.log | sed 's/.*spawned//' | cut -c1-80 | tail -25 
