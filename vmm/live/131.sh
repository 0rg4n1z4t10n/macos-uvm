#now
# Spotlight indexes the new disks during the trials.
sudo mdutil -a -i off 2>&1 | tail -3; sudo launchctl bootout system/com.apple.metadata.mds 2>&1 | tail -1; ps -axo %cpu,command -r | head -4 | cut -c1-120
