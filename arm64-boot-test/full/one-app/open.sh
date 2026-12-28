#!/bin/bash
# open.sh UID NAME   in the VM, as root, as soon as the agent answers: opens one app when the user's session is there and brings it to the front
set -uo pipefail
job=/private/tmp/dev.uvm.app.plist
cat > $job << X
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Label</key><string>dev.uvm.app</string><key>ProgramArguments</key><array><string>/usr/bin/open</string><string>-a</string><string>$2</string></array><key>ProcessType</key><string>Interactive</string></dict></plist>
X
for _ in $(seq 500); do launchctl bootstrap "gui/$1" $job 2> /dev/null && break; sleep 0.02; done
launchctl kickstart "gui/$1/dev.uvm.app"
killall -9 'Installer Progress' 2> /dev/null
for _ in $(seq 40); do
    lsappinfo info -only name "$(lsappinfo front)" | grep -qF "\"$2\"" && exit
    sleep 0.1
    launchctl asuser "$1" sudo -u "#$1" /usr/bin/open -a "$2"
done
exit 1
