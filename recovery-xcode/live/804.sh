# The Simulator's layer from its recipe to passed tests: disks, the iPhone's first start on the Mac and in a VM, then a new VM that builds the app, starts the iPhone, waits until it's calm and runs the unit and the UI test.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; unset BOOT SYSLIB; "$T/trylayers.sh" simulator
