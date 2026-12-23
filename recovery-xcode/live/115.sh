#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R="$GITHUB_WORKSPACE/recovery-xcode"
ls -d /Library/Developer/CoreSimulator/Volumes/* /Library/Developer/CoreSimulator/Caches/dyld/*/*; mount | grep -i coresim
V=/Library/Developer/CoreSimulator/Volumes/iOS_22F77
"$R/tools/share.sh" "$(realpath /Applications/Xcode_16.4.app)" /System/Volumes/Data/Library/Developer/CoreSimulator/Caches $V 2>&1 | tail -8
vmsh --put "$R/guest/setup.sh" /tmp/setup.sh
vmsh -t 100 "bash /tmp/setup.sh -n $(realpath /Applications/Xcode_16.4.app) $V /System/Volumes/Data/Library/Developer/CoreSimulator/Caches"
vmsh -t 30 'ls -la /uvm/ /var/root/Library/; ls /uvm/simcaches/dyld/*'
vmsh -t 100 'time simctl list runtimes; time simctl list devices | head -20'
