# Once the shell answers: look around.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
for i in $(seq 60); do grep -q "UVM-SHELL ready" vm/serial.log && break; sleep 5; done
python3 "$GITHUB_WORKSPACE/vmm/ci/milestones.py" vm/serial.log
grep -a "UVM-" vm/serial.log | head
vmsh 'sw_vers; uname -a; id; mount; df -h; ls /Volumes; ls -la /usr/local/uvm'
vmsh 'for t in zsh python3 git sshd ssh-keygen scp nc base64 stty dscl launchctl; do printf "%s: %s\n" $t "$(command -v $t || echo missing)"; done; ls /usr/sbin /usr/libexec | tr "\n" " "'
vmsh 'ifconfig -a; launchctl list | wc -l; launchctl list | head -100'
cp vm/serial.log log/serial-004.log
