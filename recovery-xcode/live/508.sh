# The iPhone build again (do the package receipts end the "Install Failed" message?), then signing.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
g -t 1200 "/usr/local/uvm/app.sh device; grep -c 'Install Failed' /uvm/work/device.log; /usr/local/uvm/sign.sh"
