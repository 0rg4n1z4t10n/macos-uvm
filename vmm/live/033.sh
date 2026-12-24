# 1) process 1 against launchd with only our job, three boots each, interleaved (images rebuilt each time).
# 2) launchd on demand from a process 1 boot (kill -USR1 1).
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W REBUILD=1)
for v in a b c; do
  "$T" pid1-$v "${base[@]}" PID1=1
  "$T" launchdonly-$v "${base[@]}" DISABLE=.
done
"$T" pid1-handover "${base[@]}" PID1=1
s=$(python3 -c 'import time; print(time.time())')
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 5 'kill -USR1 1' ; n=$(grep -c "UVM-SHELL ready" vm/serial.log)
for i in $(seq 240); do [ "$(grep -c "UVM-SHELL ready" vm/serial.log)" -gt "$n" ] && break; sleep 0.5; done
echo "== shell back under launchd $(python3 -c "import time; print('%.1f' % (time.time() - $s))") s after the handover"
grep -a -E "UVM-PID1|UVM-INIT|UVM-SHELL|launchd.*(hello|exiting ondemand)" vm/serial.log | tail -8 | cut -c1-150
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 120 'launchctl list | wc -l; ps ax | wc -l; for i in $(seq 40); do a=$(ipconfig getifaddr en0) && break; sleep 1; done; echo "en0 $a"'
cp vm/serial.log log/serial-handover.log
