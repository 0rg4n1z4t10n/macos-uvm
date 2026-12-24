#now
cd "$OUT"; ps axo pid,stat,etime,%cpu,command | grep epttouch | grep -v grep; pkill -f cmd-260; pkill -9 epttouch; sleep 1; ps axo pid,stat,etime,command | grep epttouch | grep -v grep
clang -O2 -o epttouch2 $GITHUB_WORKSPACE/recovery-xcode/tools/epttouch.c -framework Hypervisor 2>&1 | grep -E "error" ; codesign -f -s - --entitlements "$VMM/tools/hv.entitlements" epttouch2
./epttouch2 plain run 32 & sleep 12; ./epttouch2 plain until 32 & sleep 12; echo waited
