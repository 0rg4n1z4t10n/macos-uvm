#!/bin/bash
# Ends a live script that is still running, with its VM and disk images. Usage: stoplive.sh NUMBER-OF-THE-CALLER
for i in $(pgrep -f 'cmd-[0-9]+\.sh'); do ps -o command= -p "$i" | grep -q "cmd-$1.sh" || sudo kill "$i"; done
for p in agenttrial.sh vm-up.sh mkrecovery.sh repack.sh; do sudo pkill -f $p; done
sudo pkill -x ditto; sudo pkill -x asr
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh" > /dev/null 2>&1; sleep 3
sudo umount -f /tmp/uvm-rsys /tmp/uvm-rpre /tmp/uvm-pack-*/* 2>/dev/null
hdiutil info | awk '/^image-path/ {ok = /\.cdr$|\.new$|\.src$/} ok && /^\/dev\/disk[0-9]+[ \t]/ {print $1; ok=0}' | while read -r d; do hdiutil detach -force "$d" > /dev/null; done
exit 0
