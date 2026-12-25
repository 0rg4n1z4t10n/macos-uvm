#now
# Beside the iPhone's first start: what iOS's lsd does, which backboardd waits for (724), and CoreSimulatorBridge.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
put "$X/guest/stacks.sh"; g -t 15 'tail -2 /tmp/bs.txt; tail -4 /tmp/profile.txt | cut -c1-130; ps axo pid,time,command | grep "[/]lsd" | cut -c1-200'
g -t 400 "sed 's#\"/\$n(#\"RuntimeRoot/.*/\$n(#' /tmp/stacks.sh > /tmp/iosstacks.sh; chmod 755 /tmp/iosstacks.sh; /tmp/iosstacks.sh lsd CoreSimulatorBridge" > log/lsd725.txt; wc -l < log/lsd725.txt; grep -vE "Foundation\)|libdispatch|libxpc|CoreFoundation\)" log/lsd725.txt | head -120
