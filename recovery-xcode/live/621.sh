# The iPhone build again, then signing.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
g -t 1200 "/usr/local/uvm/app.sh device; grep 'Install Failed' /uvm/work/device.log; /usr/local/uvm/sign.sh"
