# Boot again, with OpenCore's log on the serial port.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
rm -rf vm/fb/*
time "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"
grep -a "OC: \|OCB: \|BS: \|AAPL: #\[EB|LOG:EXITBS" vm/serial.log | cut -c1-200 | tail -40
vmsh 'sw_vers; uname -a; id; mount; df -h; ls /Volumes; ls -la /usr/local/uvm'
vmsh 'for t in zsh python3 git sshd ssh-keygen scp nc base64 stty dscl launchctl; do printf "%s: %s\n" $t "$(command -v $t || echo missing)"; done; ls /usr/sbin /usr/libexec | tr "\n" " "'
vmsh 'ifconfig -a; launchctl list | wc -l; launchctl list | head -100'
