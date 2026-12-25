#!/bin/bash
# In the VM: what the uvmbuild layer needs once before xcodebuild or the Simulator. Status 75 means that launchd is
# taking over: call again over a new connection, because only what launchd's own agent starts finds its services.
here=$(cd "$(dirname "$0")" && pwd) mark=/var/run/uvm-xcode
[ -f $mark ] && exit
"$here/mounts.sh" || exit 1
if ! launchctl print system > /dev/null 2>&1; then
  [ -f $mark.asked ] || { touch $mark.asked; kill -USR1 1; }
  exit 75
fi
"$here/setup.sh" && touch $mark
