# Both tests again beside the iPhone that is up now, and the services that ran.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm > /dev/null || exit 1
g -t 1200 "/usr/local/uvm/app.sh sim"; for t in test uitest; do g -t 900 "/usr/local/uvm/app.sh $t"; done; ctl get /uvm/work/uitest.log log/uitest705.log; savelogs 705
g -t 600 /usr/local/uvm/sign.sh | sed -n "/== certificate/,\$p"
