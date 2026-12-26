# The library cache's signature in two parts, the second after the first command (later), against one for the code (new), four starts each in turns: the first command; right after it 300 short programs and 40 different ones, with what failed; then the switch to launchd.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
rm -rf hfs*; mounted withjobs hfsall; CACHE_HASHES=later mounted withjobs hfslater; cat hfs{later,all}/disk.img > /dev/null
storm() { # NAME: many programs right after the first command, then launchd
  guest "$1" '{ time -p /bin/sh -c "i=0; while [ \$i -lt 300 ]; do /usr/bin/true || echo true failed \$?; i=\$((i + 1)); done"; } 2>&1 | grep -E "real|failed"
    cd /; while read c; do perl -e "alarm 3; exec @ARGV" /bin/sh -c "$c" > /dev/null 2> /private/tmp/err < /dev/null; s=$?; [ $s = 0 ] || echo "failed $s: $c: $(head -1 /private/tmp/err | cut -c1-80)"; done <<L
ls -l /usr/bin
date
echo a | sed s/a/b/
echo a | awk 1
echo a | grep a
perl -e 1
perl -MPOSIX -MSocket -MData::Dumper -e 1
curl --version
tar --version
find /etc
ps -A
id
uname -a
sw_vers
sysctl hw
sort /etc/services
file /bin/ls
otool -L /bin/ls
codesign -dv /bin/ls
plutil -lint /System/Library/CoreServices/SystemVersion.plist
defaults read /System/Library/CoreServices/SystemVersion.plist
ioreg -l
kextstat
netstat -an
ifconfig -a
route -n get default
dscl . list /Users
launchctl version
openssl version
ssh -V
nslookup github.com
curl -sm 10 http://github.com
curl -sm 10 https://github.com
security list-keychains
xattr /bin/ls
stat /
mount
bzip2 --help
L
    awk "{print \"signature complete at\", \$1 / 1e6}" /var/run/uvm-signed 2> /dev/null; kill -USR1 1; sleep 4; launchctl print system | grep -cE "^ +[0-9]+ +-? *[0-9-]* +com.apple"; id -un' 2>&1 | tr '\n' ';' | sed "s/^/STORM $1 /"; echo
}
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfsall a=""; case $v in apple) HFS=hfsnet;; later) HFS=hfslater a=" cs_enforcement_disable=1";; esac
    BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
turns "181 182 183 184" "new later" storm
python3 "$H/ci/marks.py" <(grep -E -- "-18[1-4] " log/rows.txt) new later; python3 "$H/ci/hostspeed.py" <(grep -E -- "-18[1-4] " log/rows.txt) log new later
