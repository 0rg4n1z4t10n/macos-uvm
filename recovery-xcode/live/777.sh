# 752 again (4 processors, 7 GB, 245 services off, profiled) with timers that stay set (UVM_VMM_LAZY_TIMER=1): do they save their 37 %?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=7G PROF=$PWD/prof
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; sudo rm -f prof; . ./kdkroot.txt
simvm > /dev/null || { savelogs 777; exit 1; }
u true > /dev/null 2>&1; iosoff off.txt > /dev/null; t=$(python3 -c 'import time; print(int(time.time() - float(open("vm/t0").read())))'); echo "iPhone's start $t s after the VM's"
u -t 330 "WAIT=240 /tmp/simboot.sh" > log/boot777.txt; sed -n '/^boot/,/== phases/p' log/boot777.txt | cut -c1-140
g -t 20 'tail -14 /tmp/profile.txt | cut -c1-150'; down > /dev/null 2>&1; sudo chown "$(id -u)" prof; ls -l prof
for w in "10 60" "60 120" "120 240"; do set -- $w; python3 "$VMM/tools/kprof.py" prof --kdk "$KDKROOT" --t0 @vm/t0 --slice 20 --from $((t + $1)) --to $((t + $2)) --top 45 > "log/kprof777-$1.txt" 2>&1 & done; wait
for f in log/kprof777-*; do sed -n '/^-- self/,/^$/p' $f | head -8; grep -E "timer count|first touch, write|EPT viol" $f; done
