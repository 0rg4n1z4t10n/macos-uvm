# Where the kernel's time goes while iOS starts: the VMM's profile of the guest, names from the kernel debug kit, iOS as a map and from its own disk; then the same start with 2 processors in place of 4.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=7G
[ -f kdkroot.txt ] || "$VMM/kernel/kdk.sh" > kdkroot.txt 2> log/kdk.txt || tail -3 log/kdk.txt
. ./kdkroot.txt; offlist > off.txt; wc -l < off.txt
for v in map raw two; do
  down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; sudo rm -f prof; PROF=$PWD/prof CPUS=4; [ $v = raw ] && unset IOSDISK; [ $v = two ] && { PROF=; CPUS=2; IOSDISK=ios/disk.map; export IOSDISK; }; export PROF CPUS
  simvm > /dev/null || { savelogs 746; exit 1; }
  u true; iosoff off.txt > /dev/null; t=$(python3 -c 'import time,sys; print(int(time.time() - float(open("vm/t0").read())))'); echo "== $v: iPhone's start $t s after the VM's"
  u -t 400 "WAIT=200 /tmp/simboot.sh" > "log/boot746-$v.txt"; sed -n '/where the time/,/== phases/p' "log/boot746-$v.txt" | cut -c1-140
  g -t 10 'ps axo time,utime,command | sort -r | grep RuntimeRoot | head -6 | sed -E "s|/Volumes/ios.*RuntimeRoot/||" | cut -c1-80'; down > /dev/null 2>&1
  [ -n "$PROF" ] && { sudo chown "$(id -u)" prof; ls -l prof; python3 "$VMM/tools/kprof.py" prof --kdk "$KDKROOT" --t0 @vm/t0 --slice 20 --from $((t + 40)) --to $((t + 140)) --top 45 > log/kprof746-$v.txt 2>&1; wc -l < log/kprof746-$v.txt; sed -n '/top functions by\|self/,$p' log/kprof746-$v.txt | cut -c1-150 | head -130; }
done
