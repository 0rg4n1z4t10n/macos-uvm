# Session-mode boot disk (shell starts at once) and a journaled data disk; then look around.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
rm -rf vm/fb/*
time REBUILD=1 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"
vmsh 'sw_vers; uname -a; id; pwd; mount; df -h; ls /Volumes; ls -la /usr/local/uvm'
vmsh 'for t in zsh python3 git sshd ssh-keygen scp nc base64 openssl stty dscl launchctl; do printf "%s: %s\n" $t "$(command -v $t || echo missing)"; done; ls /usr/sbin /usr/libexec /usr/bin | tr "\n" " "'
vmsh 'ifconfig -a; launchctl list | wc -l; launchctl list | head -120'
printf 'hello file\n' > /tmp/hello.txt; "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" --put /tmp/hello.txt /tmp/hello.txt; vmsh 'cat /tmp/hello.txt'
grep -a "UVM-INIT" vm/serial.log
