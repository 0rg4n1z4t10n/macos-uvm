#!/bin/bash
# putdevice.sh: put device.sh's iPhone on the work disk, as the VM's only device.
cd "$OUT" || exit 1
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}')
to=$m/root/Library/Developer/CoreSimulator/Devices; sudo rm -rf "$to"; sudo mkdir -p "$to"
sudo tar -C "$to" -xf device.tar; sudo chown -R 0:0 "$to"; sudo ls "$to"; hdiutil detach "$d" > /dev/null
