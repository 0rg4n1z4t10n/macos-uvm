# In 728's VM, whose iPhone is up: the app and its tests built, unit tests, UI test.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
put "$X"/guest/{app,stuck,sign}.sh
g -t 900 "/tmp/app.sh sim"; for t in test uitest; do g -t 600 "/tmp/app.sh $t"; ctl get "/uvm/work/$t.log" "log/$t-730.log"; done; savelogs 730
g -t 200 "/tmp/sign.sh certificate"
