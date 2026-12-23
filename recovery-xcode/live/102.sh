cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
v=$(mount | awk '/Volumes\/iOS_22F77/ {print $1}'); r=$(diskutil info "$v" | awk '/APFS Physical Store:/ {print $NF}' | sed 's/s[0-9]*$//')
echo "runtime disk $r"; MEM=8192 $T/vm.sh start "$PWD/root.raw" "$PWD/work.dmg" "/dev/r$r,ro"; time $T/vm.sh wait 240
grep -v "vmx_set\|fbuf\|vcpu" vm/vmm.err | head -10
h=$(ifconfig | awk '/^bridge1/ {f=1} f && /inet / {print $2; exit}'); echo "host address $h"
vmsh -t 60 'sw_vers; sysctl hw.memsize hw.optional.avx2_0; launchctl managername; launchctl manageruid; id; df -h; ls /dev/disk*; ls -la /System/Library/dyld | head -4'
vmsh -t 100 "ipconfig set en0 DHCP; for i in \$(seq 30); do a=\$(ipconfig getifaddr en0) && break; sleep 1; done; echo address \$a; ping -c 2 $h"
vmsh -t 120 "/usr/local/uvm/setup.sh $h /System/Volumes/Data$(readlink -f /Applications/Xcode.app)"
