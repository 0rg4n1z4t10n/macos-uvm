# What else of Xcode works in the VM: archive, shaders, Swift packages, debugger, the tools for devices and uploads.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; cp -c fresh.dmg work.dmg; export MEM=6G
simvm || { savelogs 802; exit 1; }
g -t 1500 /usr/local/uvm/more.sh; savelogs 802
