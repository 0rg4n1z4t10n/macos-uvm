# After the early start: does the rest of recovery still come up? Serial devices for a console-free channel.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
sleep 30
vmsh 'echo "uptime: $(( $(date +%s) - $(sysctl -n kern.boottime | awk "{print \$4}" | tr -d ,) )) s"; ls /Volumes; launchctl list | wc -l; ls /dev/cu.* /dev/tty.* 2>&1 | head; kextstat 2>/dev/null | grep -i -E "serial|16x50|uart"; ioreg -l 2>/dev/null | grep -i -E "PNP0501|16550|serial" | head'
grep -a "exiting ondemand\|UVM-INIT" vm/serial.log | cut -c1-150
cp vm/serial.log log/serial-early-after.log
