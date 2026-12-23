#now
cd "$OUT"; $GITHUB_WORKSPACE/recovery-xcode/tools/vm.sh stop; pkill -f cmd-105.sh; pkill -f vmsh.py
tail -4 root.raw.jobs.txt; grep -c "^off" root.raw.jobs.txt; grep -a "OC:\|Aborted" vm/serial.log | tail -5 | cut -c1-200; grep -a "AHCI" vm/serial.log | head -20 | cut -c1-200; diskutil info disk4 | grep -E "Block Size|Read-Only|Protocol"; grep -a -m1 -n "on-demand-only mode" vm/serial.log | cut -c1-200;  grep -a "loginwindow transf\|boot-task\|bootcomplete\|Early boot\|early boot" vm/serial.log | cut -c1-220 | tail
