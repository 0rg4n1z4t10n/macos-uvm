# After the switch to launchd a command came back empty in 2 of 6 starts with the signature in two parts, in none of 6 without (live 201). With what status, and what does the kernel say?
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
[ -s hfslater/image.json ] || { CACHE_HASHES=later mounted withjobs hfslater; cat hfslater/disk.img > /dev/null; }
after() {
  guest "$1" 'curl --version > /dev/null; sysctl -w vm.cs_debug=1; kill -USR1 1'; sleep 4; local i st bad=0
  for i in 1 2 3 4 5 6 7 8; do guest "$1" 'echo after the switch' > one.txt 2>&1; st=$?; [ $st = 0 ] || { bad=$((bad + 1)); echo "$1 command $i: status $st $(cat one.txt)"; }; done; echo "$1: $bad of 8 failed"
  [ $bad = 0 ] || { for c in "/usr/bin/true" "/bin/bash -c :" "/bin/sh -c :" "/usr/local/uvm/signed -p"; do sudo python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 20 -- $c > one.txt 2>&1; echo "$c: status $? $(head -c 300 one.txt)"; done; sudo python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 20 -- /sbin/dmesg 2>&1 | grep -vE "bad offset" | tail -40 | cut -c1-240; cat "vm-$1/serial.log" | tail -5; }
}
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; unset UVM_VMM_CACHE_LATER; case $v in apple) HFS=hfsnet;; later) HFS=hfslater; export UVM_VMM_CACHE_LATER=1;; esac
    BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
turns "221 222 223 224 225 226 227 228 229 230" "later" after
