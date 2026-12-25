# The signature in two parts without the boot argument: the VMM turns the kernel's check of the library cache off until the agent first calls (later), against one signature for the code (new). Six starts each in turns; is the check on for the first command; a launchd switch at the end of each and a command over a new connection.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
rm -rf hfs*; mounted withjobs hfsall; CACHE_HASHES=later mounted withjobs hfslater; cat hfs{later,all}/disk.img > /dev/null
after() { grep -h "library cache" "vm-$1/vmm.err"; guest "$1" 'sysctl vm.cs_system_enforcement; cat /var/run/uvm-signed 2> /dev/null; for i in 1 2; do { time -p curl --version > /dev/null; } 2>&1 | grep real; done; kill -USR1 1'; sleep 5; guest "$1" 'echo after the switch; sysctl vm.cs_system_enforcement; ls /private/var/run/uvm-signed; launchctl print system | grep -c "com.apple"' 2>&1 | tr '\n' ' '; echo; }
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; unset UVM_VMM_CACHE_LATER; case $v in apple) HFS=hfsnet;; later) HFS=hfslater; export UVM_VMM_CACHE_LATER=1;; esac
    BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
turns "211 212 213 214 215 216" "new later" after
python3 "$H/ci/marks.py" <(grep -E -- "-21[1-6] " log/rows.txt) new later; python3 "$H/ci/hostspeed.py" <(grep -E -- "-21[1-6] " log/rows.txt) log new later
