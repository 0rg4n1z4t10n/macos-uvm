# Boot recovery into our serial shell and look around.
set -x
time "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"
cp vm/serial.log log/serial-boot.log
cp "$OUT/vm/facts.txt" log/facts.txt
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
vmsh 'sw_vers; uname -a; id; mount; df -h; ls /Volumes; ls -la /usr/local/uvm'
vmsh 'for t in zsh python3 git sshd ssh-keygen scp nc base64 stty dscl launchctl; do printf "%s: %s\n" $t "$(command -v $t || echo missing)"; done; ls /usr/sbin | head -100'
vmsh 'ifconfig -a; launchctl list | head -80'
cp "$OUT/vm/serial.log" log/serial-001.log
