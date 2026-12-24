# Our process 1 against Apple's launchd with only our agent as its job, plain and with its boot tasks trimmed; three boots each, interleaved.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
image uvm
image trim PID1= TRIM=1 JOB=agent DISABLE=.
image launchd PID1= EARLY= JOB=agent DISABLE=.
grep -a -E "boot-task|Early boot|Doing boot" vm/serial.log | cut -c1-170 | tail -40
for v in b c; do boot uvm uvm-$v; boot trim trim-$v PID1=; boot launchd launchd-$v PID1=; done
