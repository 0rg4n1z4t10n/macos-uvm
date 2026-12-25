# codesign -v reads a program page by page past the file cache: 30 s for node's 120 MB. Does it take the pages from memory when the file was read before, and how long is a 4 KB read past the cache?
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd|syspolicyd|ocspd|trustdFileHelper|taskgated|nsurlsessiond|networkd|systemkeychain|keybagd|usermanagerd|cryptexd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
K='MobileFileIntegrity|com.apple.trustd|dirhelper|com.apple.securityd|systemkeychain|cfprefsd|opendirectoryd|authd|notifyd'; [ -s hfssign/image.json ] || mounted withjobs hfssign
none() { :; }
eval "$(sed -n '/^net() {/,/^}/p' "$W/vmm/live/167.sh")"
turns() { # ROUNDS VARIANTS WHAT: starts in turns
  local r i v n k; k=($2); n=${#k[@]}
  for r in $1; do for ((i = 0; i < n; i++)); do
    v=${k[$(((i * (r % 2 ? 1 : n - 1) + r) % n))]}; HFS=hfslater a=""; unset UVM_VMM_CACHE_LATER; case $v in apple) HFS=hfsnet;; now) ;; cs) a=" $CS";; amfi) a=" $AMFI";; off) a=" $CS $AMFI";; esac
    BOOT_ARGS="$KCARGS$a" one hfs-$v-$r | cut -c1-60; $3 hfs-$v-$r
    down hfs-$v-$r; rm -f "vm-hfs-$v-$r/boot.kc"
  done; done
}
CS=cs_enforcement_disable=1 AMFI=amfi_get_out_of_my_way=1
R=$(ls -d ~/actions-runner/cached ~/actions-runner 2> /dev/null | while read -r d; do [ -x "$d/bin/Runner.Listener" ] && echo "$d" && break; done); N=$(ls -d "$R"/externals/node2*/bin/node | tail -1); G=/Library/Developer/CommandLineTools/usr; ls -d "$R" "$N" "$G/bin/git"
if [ ! -f tools.dmg ]; then
  mkdir -p tools/git/bin tools/git/libexec tools/git/share; cp -RL "$R/bin" tools/runner; cp "$N" tools/node; cp -R $G/bin/git tools/git/bin/; cp -R $G/libexec/git-core tools/git/libexec/; cp -R $G/share/git-core tools/git/share/; du -sh tools
  for f in tools/node tools/runner/Runner.Listener tools/git/bin/git; do codesign -dv "$f" 2>&1 | grep -E "^(Identifier|CodeDirectory|TeamIdentifier)" | tr '\n' ' '; echo; done
  hdiutil create -quiet -srcfolder tools -fs HFS+ -volname tools -layout GPTSPUD -format UDRW tools.dmg
fi
node() { # NAME: until node has answered over a new connection, from VM start
  local t=$1 i; for i in $(seq 60); do if sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 20 -- /Volumes/tools/node --version > one.txt 2>&1; then break; fi; sleep 0.1; done
  python3 -c "import time; print('NODE $t %.2f s after VM start, try $i:' % (time.time() - float(open('vm-$t/t0').read())), open('one.txt').read().strip()[:80])" | tee -a log/node.txt; }
printf '#include <stdio.h>\nint main(void) { puts("whole program"); return 0; }\n' > p.c; cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o p p.c; cp /usr/bin/sample sample-host
printf '#include <stdio.h>\nint main(void) { puts("whole program"); return 0; }\n' > p.c; cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o p p.c
cat > nocache.c <<'C'
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
int main(int argc, char **argv) {
	size_t size = strtoul(argv[2], NULL, 0), n = 0, limit = strtoul(argv[3], NULL, 0); void *p = valloc(size); int fd = open(argv[1], O_RDONLY);
	struct timespec a, b; ssize_t r; fcntl(fd, F_NOCACHE, 1); clock_gettime(CLOCK_MONOTONIC, &a);
	while (n < limit && (r = read(fd, p, size)) > 0) n++;
	clock_gettime(CLOCK_MONOTONIC, &b); double s = b.tv_sec - a.tv_sec + (b.tv_nsec - a.tv_nsec) / 1e9;
	printf("%zu reads of %zu bytes past the cache: %.3f s, %.0f us each\n", n, size, s, s / n * 1e6); return argc < 4; }
C
cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o nocache nocache.c && codesign -f -s - nocache
cat > read.sh <<'T'
cd /private/var/tmp; export HOME=/private/var/root; N=/Volumes/tools/node; TIMEFORMAT='%2R s'
./nocache $N 4096 2000; ./nocache $N 65536 200; ./nocache $N 1048576 50; time cat $N > /dev/null; ./nocache $N 4096 2000
for i in 1 2; do time codesign -v $N; echo "node read before, $i: status $?"; done; time codesign -v /Volumes/tools/git/bin/git; echo "git: status $?"
time cp $N n; time codesign -v n; echo "copy in memory: status $?"
T
t=hfs-signread-1; HFS=hfssign DISKS=tools.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60; for f in read.sh nocache; do sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put $f /private/var/tmp/$f; done; guest $t 'chmod 755 /private/var/tmp/nocache; kill -USR1 1'; sleep 6
./nocache tools/node 4096 2000; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" exec --timeout 200 -- /bin/bash /private/var/tmp/read.sh 2>&1 | cut -c1-300; down $t
