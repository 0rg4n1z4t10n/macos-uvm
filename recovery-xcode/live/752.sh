# Where the kernel's time goes in the iPhone's first 4 minutes, now that no disk read stops a processor and a disk answers several reads at once (reads-side-by-side.patch).
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=7G READ_NOW=128 PROF=$PWD/prof
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; sudo rm -f prof
grep -q READ_SLOW "$VMM/hv/src/lib/block_if.c" || git -C "$VMM/.." apply "$X/reads-side-by-side.patch"; make -C "$VMM/hv" > make.log 2>&1 || { tail make.log; exit 1; }
[ -s off.txt ] || offlist > off.txt; [ -f kdkroot.txt ] || "$VMM/kernel/kdk.sh" > kdkroot.txt 2> log/kdk.txt; . ./kdkroot.txt
simvm > /dev/null || { savelogs 752; exit 1; }
u true; iosoff off.txt > /dev/null; t=$(python3 -c 'import time; print(int(time.time() - float(open("vm/t0").read())))'); echo "iPhone's start $t s after the VM's"
u -t 320 "WAIT=240 /tmp/simboot.sh" > log/boot752.txt; sed -n '/where the time/,/== phases/p' log/boot752.txt | cut -c1-140
down > /dev/null 2>&1; sudo chown "$(id -u)" prof; ls -l prof
for w in "10 60" "60 120" "120 240"; do set -- $w; python3 "$VMM/tools/kprof.py" prof --kdk "$KDKROOT" --t0 @vm/t0 --slice 20 --from $((t + $1)) --to $((t + $2)) --top 45 > "log/kprof752-$1.txt" 2>&1 & done; wait; wc -l log/kprof752-*
