cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
C=/System/Volumes/Data/Library/Developer/CoreSimulator/Caches
vmsh -t 90 "/usr/local/uvm/setup.sh -n /Applications/Xcode_16.4.app /Library/Developer/CoreSimulator/Volumes/iOS_22F77 $C"
vmsh -t 60 'ls -la /uvm/ /var/root/Library/; ls /uvm/simcaches/dyld/*'
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
vmsh -t 60 "time $S list runtimes; time $S list devices | head -20"
