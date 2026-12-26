vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vmsh 'cat /etc/rc.cdrom.sh; echo ===; ls -la /var/db/com.apple.xpc.launchd; ls /usr/libexec | grep -i -E "rc|data-tasks"; cat /etc/rc.common | head -5'
vmsh "perl -ne 'print \"\$1\\n\" while /([\\x20-\\x7e]{6,})/g' /sbin/launchd | grep -i -E 'console|ondemand|on-demand|verbose|serial|log-level|flush' | sort -u | head -80"
