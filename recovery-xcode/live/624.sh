# Where the iPhone's start in the VM goes: again in the same VM without the services in ios-off.txt, then with all of them.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
simvm || exit 1
echo "== first start in a VM"; sed -n '/== where the time went/,/== processes/p' log/boot623.txt
g -t 1200 "echo '== without them'; /usr/local/uvm/restart.sh"
g -t 1500 "S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl; export HOME=/var/root
id=\$(\$S list devices | grep uvm-iphone | grep -oE '[0-9A-F-]{36}' | head -1); all() { while read -r l; do \$S spawn \$id launchctl \$1 user/foreground/\$l; done < /uvm/ios-off.txt > /dev/null 2>&1; }
all enable; echo '== with all services'; /usr/local/uvm/restart.sh; all disable"
