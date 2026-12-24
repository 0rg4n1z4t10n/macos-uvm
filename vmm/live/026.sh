# Inventory for the minimal base and the control channel.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vmsh 'plutil -p /System/Library/Extensions/AppleVirtIO.kext/Contents/Info.plist | grep -E "CFBundleIdentifier|IOClass|IOPCIMatch|IOProviderClass|IONameMatch|\"[A-Za-z]+\" =>" | head -80'
vmsh 'sysctl -a 2>/dev/null | grep -i -E "vsock|virtio" | head; ls /dev | grep -i -E "vsock|virt|cu\." '
vmsh 'du -sh /System/Library/Templates/Data; du -sm /System/Library/Templates/Data/* /System/Library/Templates/Data/private/* 2>/dev/null | sort -rn | head; ls -la /sbin/launchd; file /sbin/launchd 2>/dev/null; ls /usr/libexec/bs-* /usr/libexec/rc.*'
vmsh 'cat /usr/libexec/rc.temporaryDataVolume.sh 2>/dev/null | head -80'
vmsh 'launchctl list | awk "\$1 != \"-\"" | head -60; ps axo pid,etime,command | head -80'
