# Inventory for the minimal base and the control channel.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vmsh 'plutil -p /System/Library/Extensions/AppleVirtIO.kext/Contents/Info.plist | grep -E "CFBundleIdentifier|IOClass|IOPCIMatch|IOProviderClass|IONameMatch|\"[A-Za-z]+\" =>" | head -80'
vmsh 'sysctl -a 2>/dev/null | grep -i -E "vsock|virtio" | head; ls /dev | grep -i -E "vsock|virt|cu\." '
vmsh 'du -sh /System/Library/Templates/Data; du -sm /System/Library/Templates/Data/* /System/Library/Templates/Data/private/* 2>/dev/null | sort -rn | head; ls -la /sbin/launchd; file /sbin/launchd 2>/dev/null; ls /usr/libexec/bs-* /usr/libexec/rc.*'
vmsh 'cat /usr/libexec/rc.temporaryDataVolume.sh 2>/dev/null | head -80'
vmsh 'launchctl list | awk "\$1 != \"-\"" | head -60; ps axo pid,etime,command | head -80'
vmsh 'ls -la /System/Library/dyld /System/Cryptexes /System/Volumes/Preboot/Cryptexes 2>&1 | head -20; mount; ls /sbin/mount_* /usr/sbin/sysctl; sysctl kern.bootargs kern.osversion hw.memsize'
vmsh 'ls -la /System/Volumes/Data/private; ls /System/Volumes/Data/private/var/db | head -40'
