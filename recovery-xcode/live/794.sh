# From started.dmg: the same iPhone's second start in another VM, and the UI test.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; export IOSDISK=ios/disk.map MEM=6G LAZY=1
[ -s started.dmg ] || exit 1; down > /dev/null 2>&1; cp -c started.dmg work.dmg; simvm | grep -E "VM ready|set up" || { savelogs 794; exit 1; }
u true > /dev/null 2>&1; iosoff off.txt > /dev/null
u -t 1000 "WAIT=900 /tmp/simboot.sh" > log/boot794.txt; sed -n '/^boot/,/== phases/p' log/boot794.txt | cut -c1-140; sed -n '/== phases/,/== proc/p' log/boot794.txt | tail -5; ctl get /uvm/tmp/shot.png log/shot794.png
for t in uitest test; do u -t 700 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-794.log"; done; savelogs 794; down
