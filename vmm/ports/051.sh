# uvm-init share: the first -v of a VM, timed, and what it can't do.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; mkdir -p two three; w=/usr/local/uvm/uvm-init
g() { guest $k "$@" 2>&1; }
for i in 1 2 3; do k=am$i; rm -rf vm-$k two/* three/*; echo from the host > two/there; SHARES="two=$PWD/two
three=$PWD/three" boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
  case $i in
    1) g "time $w share two /src three /deep/er; mount; cat /src/there; echo guest > /deep/er/g" | grep -v "^$\|user\|sys";;
    2) g "time $w writable /src; time $w share two /src; time $w share three /src3; echo guest > /src3/g; $w share nothere /src4; echo \$?; $w share two /src5; echo \$?" | grep -v "^$\|user\|sys";;
    3) g "time /sbin/mount_virtiofs; $w writable /src /src3; time /sbin/mount_virtiofs two /src; time $w share three /src3; echo guest > /src3/g" | grep "real\|error\|not";;
  esac
  ok "what the guest wrote" "$(cat three/g)" guest
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done
