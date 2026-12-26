# Remake the boot disk with the pure-perl decoder (recovery perl has no MIME::Base64) and look around.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
rm -f vm/uvmrec.cdr; rm -rf vm/fb/*
time "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"
vmsh 'sw_vers; uname -a; id; mount; df -h; ls /Volumes; ls -la /usr/local/uvm'
vmsh 'for t in zsh python3 git sshd ssh-keygen scp nc base64 openssl stty dscl launchctl; do printf "%s: %s\n" $t "$(command -v $t || echo missing)"; done; ls /usr/sbin /usr/libexec /usr/bin | tr "\n" " "'
vmsh 'ifconfig -a; launchctl list | wc -l; launchctl list | head -120'
printf 'hello file\n' > /tmp/hello.txt; "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" --put /tmp/hello.txt /Volumes/uvmdata/hello.txt; vmsh 'cat /Volumes/uvmdata/hello.txt'
