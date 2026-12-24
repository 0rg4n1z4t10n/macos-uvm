#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
C=/System/Volumes/Data/Library/Developer/CoreSimulator/Caches
grep -a "vtnet" vm/vmm.err | sort | uniq -c | head
vmsh -t 20 'uptime; ifconfig en0; ipconfig getoption en0 router; ping -c2 -t3 192.168.65.1; ps ax | grep -c configd'
vmsh -t 70 "/usr/local/uvm/setup.sh -n /Applications/Xcode_16.4.app /Library/Developer/CoreSimulator/Volumes/iOS_22F77 $C"
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
vmsh -t 60 "ls /uvm/simcaches/dyld/*; time $S list runtimes; time $S list devices | head -20"
