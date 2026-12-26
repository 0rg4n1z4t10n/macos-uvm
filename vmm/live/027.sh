# -W (MSI instead of MSI-X) for the virtio-net MAC; vsock device present?; then a boot without the framebuffer.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
up() { "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; sudo rm -f /var/db/dhcpd_leases; s=$SECONDS; env "$@" "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"; echo "== shell ready $((SECONDS - s)) s after vm-up ($*)"; cp vm/serial.log "log/serial-$tag.log"; }
tag=msi; up NET=1 VSOCK=1 VMM_FLAGS=-W
t=$SECONDS; vmsh 'echo pong'; echo "== first command answered in $((SECONDS - t)) s"
vmsh -t 90 'for i in $(seq 60); do a=$(ipconfig getifaddr en0) && break; sleep 1; done; echo "en0 $a after $i s"; ifconfig en0 | grep -E "ether|inet"; ping -c 3 -t 5 192.168.65.1; curl -sS -m 15 -o /dev/null -w "github %{http_code} %{time_total}s\n" https://github.com'
vmsh 'ioreg -l -w0 | grep -i -E "virtio|vsock|IOPCIPrimaryMatch|\"device-id\"" | head -40; ls /dev | grep -i -E "vsock|sock"'
sudo cat /var/db/dhcpd_leases; ls -la vm/vsock
tag=nofb; up NET=1 FB=0 VMM_FLAGS=-W
t=$SECONDS; vmsh 'echo pong; sysctl -n kern.boottime'; echo "== first command answered in $((SECONDS - t)) s"
