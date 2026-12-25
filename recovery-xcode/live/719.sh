# A new VM with that disk: iOS finds its apps where its database has them. The iPhone's start, both tests, signing by certificate name.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c warm.dmg work.dmg; simvm > /dev/null || { savelogs 719; exit 1; }
g -t 1100 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot719.txt; grep -E "^boot|where the time" -A40 log/boot719.txt | grep -v "^PNG\|Detected" | cut -c1-150; ctl get /uvm/tmp/shot.png log/shot719.png
for t in test uitest; do g -t 600 "/usr/local/uvm/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-719.log"; done; savelogs 719
g -t 300 /usr/local/uvm/sign.sh | sed -n "/== certificate/,\$p"
