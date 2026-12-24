# Rebuild the disks with the new init (KeepAlive job, recoveryosd off, data volume mounted by init) and boot.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
time REBUILD=1 "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"
vmsh 'sw_vers; uname -a; id; mount; df -h; ls /Volumes; ls -la /usr/local/uvm'
vmsh 'for t in zsh python3 git sshd ssh-keygen scp nc base64 stty dscl launchctl; do printf "%s: %s\n" $t "$(command -v $t || echo missing)"; done; ls /usr/sbin /usr/libexec | tr "\n" " "'
vmsh 'ifconfig -a; launchctl list | wc -l; launchctl list | head -100'
