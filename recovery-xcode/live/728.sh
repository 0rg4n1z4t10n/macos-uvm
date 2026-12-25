# A new VM with that disk: iOS finds its apps where its database has them. The iPhone's start, what backboardd waits on (the UI test's message to it isn't taken), both tests, signing by certificate name.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c warm.dmg work.dmg; simvm > /dev/null || { savelogs 728; exit 1; }
g -t 1100 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot728.txt; grep -E "^boot|where the time" -A40 log/boot728.txt | grep -v "^PNG\|Detected" | cut -c1-150; ctl get /uvm/tmp/shot.png log/shot728.png
put "$X"/guest/{app,stuck,stacks,sign}.sh; g -t 400 "/tmp/stacks.sh backboardd" > log/backboardd728.txt; wc -l log/backboardd728.txt; grep -E "Thread_|AX|Accessib|Audio|mach_msg2_trap|semaphore|xpc" log/backboardd728.txt | head -90
for t in test uitest; do g -t 600 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-728.log"; done; savelogs 728
g -t 300 "/tmp/sign.sh certificate"
