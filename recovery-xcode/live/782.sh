# From started.dmg, whose iPhone started once in a VM: the start, both tests, the certificate's signature.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; [ -s ios/disk.map ] && export IOSDISK=ios/disk.map; export MEM=6G
down > /dev/null 2>&1; [ -s started.dmg ] || exit 1; cp -c started.dmg work.dmg; simvm | grep -E "VM ready|set up" || { savelogs 782; exit 1; }
u true > /dev/null 2>&1; iosoff off.txt > /dev/null
u -t 1000 "WAIT=900 /tmp/simboot.sh" > log/boot782.txt; sed -n '/^boot/,/== phases/p' log/boot782.txt | cut -c1-140; sed -n '/== phases/,/== proc/p' log/boot782.txt | tail -5; ctl get /uvm/tmp/shot.png log/shot782.png
for t in test uitest; do u -t 900 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-782.log"; done; savelogs 782
u -t 200 "/tmp/sign.sh certificate"
