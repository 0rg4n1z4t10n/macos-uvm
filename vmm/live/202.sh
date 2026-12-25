# After the switch to launchd each command ended at once in 3 of 12 starts (live 201, 202). The agent before gave its listening socket away while only a message held it, which the kernel's collector of lost sockets can shut. The agent before the fix (old) and with it (fixed), eight switches each in turns, while a program makes the collector run all the time.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
[ -s hfsall/image.json ] || { rm -rf hfs*; mounted withjobs hfsall; }
cp "$W/vmm/guest/agent.c" agent.new; curl -sf https://raw.githubusercontent.com/0rg4n1z4t10n/macos-uvm/5f4c7039f1aed7d72d9ea90d217316c226f89125/vmm/guest/agent.c > "$W/vmm/guest/agent.c" || exit 1
build && mounted withjobs hfsold; cp agent.new "$W/vmm/guest/agent.c"; build; cmp -s hfsold/disk.img hfsall/disk.img && echo the images are the same; cat hfs{old,all}/disk.img > /dev/null
after() {
  guest "$1" 'perl -e "while (1) { socketpair(A, B, 1, 1, 0); close A; close B; }" > /dev/null 2>&1 & sleep 0.3; kill -USR1 1'; sleep 5; local i st bad=0
  for i in 1 2 3 4 5 6 7 8; do guest "$1" 'echo after the switch' > one.txt 2>&1; st=$?; [ $st = 0 ] || { bad=$((bad + 1)); echo "$1 command $i: status $st $(cat one.txt)"; }; done; echo "$1: $bad of 8 failed"
  [ $bad = 0 ] || { sudo python3 "$B/uvmctl.py" --vsock "vm-$1" get /private/var/log/uvm-agent.log agent.log; sudo cat agent.log | tail -12; tail -5 "vm-$1/serial.log"; tail -5 "vm-$1/vmm.err"; }
}
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; case $v in apple) HFS=hfsnet;; old) HFS=hfsold;; esac
    BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
turns "231 232 233 234 235 236 237 238" "old fixed" after
