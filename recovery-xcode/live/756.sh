# More room for the Mac under the VM: 3 processors, 5 GB, the Mac's file cache emptied first, and time slices of 100 ms in place of 10 (preempt=10), as each timer and each new page costs up to 1 ms here (752). A normal user's iPhone without 245 services: start, build, both tests, the certificate's signature.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=5G CPUS=3 EXTRA_ARGS=preempt=10
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; sudo purge; vm_stat | sed -n 2,6p | tr '\n' ' '; echo
simvm || { savelogs 756; exit 1; }
u true > /dev/null; iosoff off.txt > /dev/null; g 'sysctl hw.ncpu kern.bootargs' | cut -c1-300
(sleep 180; g -t 20 'ps axo utime,time,command | grep RuntimeRoot | grep -v grep | awk "{split(\$1,a,\"[:.]\"); u+=a[1]*60+a[2]+a[3]/100; split(\$2,b,\"[:.]\"); t+=b[1]*60+b[2]+b[3]/100; n++} END {print \"after 180 s: \" n \" iOS programs, user time \" u \" s of \" t}"'; vm_stat | sed -n 2p) &
u -t 800 "WAIT=600 /tmp/simboot.sh" > log/boot756.txt; sed -n '/^boot/,/== phases/p' log/boot756.txt | cut -c1-140; sed -n '/== phases/,/== proc/p' log/boot756.txt | tail -5; ctl get /uvm/tmp/shot.png log/shot756.png
u -t 900 "/tmp/app.sh sim"; for t in test uitest; do u -t 600 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-756.log"; done; savelogs 756
u -t 200 "/tmp/sign.sh certificate"
