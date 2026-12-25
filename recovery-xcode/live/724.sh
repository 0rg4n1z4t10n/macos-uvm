# A new VM with that disk: iOS finds its apps where its database has them. The iPhone's start, both tests, signing by certificate name.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c warm.dmg work.dmg; simvm > /dev/null || { savelogs 724; exit 1; }
g -t 1100 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot724.txt; grep -E "^boot|where the time" -A40 log/boot724.txt | grep -v "^PNG\|Detected" | cut -c1-150; ctl get /uvm/tmp/shot.png log/shot724.png
put "$X"/guest/{app,stuck}.sh; for t in test uitest; do g -t 600 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-724.log"; done; savelogs 724
g -t 300 /usr/local/uvm/sign.sh | sed -n "/== certificate/,\$p"
