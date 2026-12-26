# New session: boot with networking, then get user lookups working for sshd.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
( while sleep 20; do cp vm/serial.log log/serial.log 2>/dev/null; done ) &
sudo rm -f /var/db/dhcpd_leases
time NET=1 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"
vmsh 'plutil -p /System/Library/LaunchDaemons/com.apple.opendirectorydInstaller.plist; ls /System/Library/LaunchDaemons.uvm-disabled 2>/dev/null'
vmsh -t 60 'for i in $(seq 40); do a=$(ipconfig getifaddr en0) && break; sleep 1; done; echo "en0: $a after $i s"'
sudo cat /var/db/dhcpd_leases
