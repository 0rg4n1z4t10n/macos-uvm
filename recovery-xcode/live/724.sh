#now
# Beside the iPhone's first start: backboardd's threads once it has reported in.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
for _ in $(seq 60); do g -t 15 "grep -q 'System App' /tmp/bs.txt" 2> /dev/null && break; sleep 5; done
put "$X/guest/stacks.sh"; g -t 500 "/tmp/stacks.sh backboardd" > log/backboardd724.txt; wc -l < log/backboardd724.txt; grep -E "Thread_|AX|Accessib|Audio|trap|xpc|wait" log/backboardd724.txt | head -100
