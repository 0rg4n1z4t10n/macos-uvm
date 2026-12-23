#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 30 'ioreg -rw0 -c AppleAPFSVolume | grep -E "AppleAPFSVolume  |\"(FullName|BSD Name|Role)\"" | cut -c1-120; ioreg -rw0 -c IOMedia | grep -E "\"(BSD Name|Content)\"" | paste - - | cut -c1-150'
vmsh -t 40 'mount_apfs -o noatime /dev/disk4s1 /uvm; echo "mount rc $?"; mount | grep uvm; ls -la /uvm; df -h /uvm | tail -1'
vmsh -t 40 'ifconfig en0; ipconfig getifaddr en0; ps axo pid,comm | grep -iE "configd|ipconf|diskarb|apfsd" '
