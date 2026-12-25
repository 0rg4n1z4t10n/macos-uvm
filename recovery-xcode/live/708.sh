# The three layers for uvm: each made on this Mac, started in a VM and checked once.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; "$T/trylayers.sh" compile build simulator
