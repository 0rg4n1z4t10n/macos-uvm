# 756 again with timers that stay set (UVM_VMM_LAZY_TIMER=1): the start, the build, both tests, the certificate's signature.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=5G CPUS=3 EXTRA_ARGS=preempt=10
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; sudo purge; vm_stat | sed -n 2,6p | tr '\n' ' '; echo
simvm || { savelogs 757; exit 1; }
u true > /dev/null; iosoff off.txt > /dev/null; g 'sysctl hw.ncpu kern.bootargs' | cut -c1-300
(sleep 180; g -t 20 'ps axo utime,time,command | grep RuntimeRoot | grep -v grep | awk "{split(\$1,a,\"[:.]\"); u+=a[1]*60+a[2]+a[3]/100; split(\$2,b,\"[:.]\"); t+=b[1]*60+b[2]+b[3]/100; n++} END {print \"after 180 s: \" n \" iOS programs, user time \" u \" s of \" t}"'; vm_stat | sed -n 2p) &
u -t 800 "WAIT=600 /tmp/simboot.sh" > log/boot757.txt; sed -n '/^boot/,/== phases/p' log/boot757.txt | cut -c1-140; sed -n '/== phases/,/== proc/p' log/boot757.txt | tail -5; ctl get /uvm/tmp/shot.png log/shot757.png
u -t 900 "/tmp/app.sh sim"; for t in test uitest; do u -t 600 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-757.log"; done; savelogs 757
u -t 200 "/tmp/sign.sh certificate"
