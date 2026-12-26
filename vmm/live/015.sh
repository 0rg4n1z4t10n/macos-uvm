# Where the boot scripts live, and what makes launchd log to the console.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vmsh 'ls -la /etc/rc* /System/Library/Templates/Data/private/etc/ 2>&1 | head -40; for f in /etc/rc.cdrom /etc/rc.prelogindata /etc/rc.temporaryDataVolume; do echo "=== $f"; cat $f 2>/dev/null | head -60; done'
vmsh 'nvram -p 2>&1 | head; sysctl kern.bootargs; ls /var/db/ | head -40; ls -la /System/Library/xpc/ /var/db/com.apple.xpc.launchd 2>&1 | head'
vmsh 'strings /sbin/launchd | grep -i -E "console|log-to|verbose|ondemand|boot-task" | head -60'
