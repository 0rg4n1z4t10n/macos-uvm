#now
# 226 again: the kernel only takes a library cache that belongs to root, so the layer's files do; 226 waits for ever and is ended first.
pkill -f 226.sh; sleep 1; sudo pkill -TERM uvm-vmm-core; while pgrep uvm-vmm-core > /dev/null; do sleep 0.2; done
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
K='amfid|MobileFileIntegrity|trustd|cfprefsd|opendirectoryd|diskarbitrationd|securityd|securityd_service|configd|mDNSResponder|syslogd|notifyd|distnoted|coreservicesd|diskimages|hdiejectd|storagekitd|kernelmanagerd|dirhelper|secinitd|containermanagerd|UserEventAgent|authd|tccd|logd|syspolicyd|ocspd|trustdFileHelper|taskgated|nsurlsessiond|networkd|systemkeychain|keybagd|usermanagerd|cryptexd'
withjobs() { sudo env KEEP="$K" "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
K='^nothing$'; [ -s hfsnone/image.json ] || mounted withjobs hfsnone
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
C=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; sw_vers -productVersion -buildVersion; ls -la $C | head -12; df -h . | tail -1
hdiutil attach -nobrowse -owners on -mountpoint "$PWD/lm" libs.dmg > /dev/null && sudo chown -R 0:0 lm/dyld_shared_cache* lm/uvm-layer.json; sudo chown 0:0 lm; ls -la lm | head -5; hdiutil detach "$PWD/lm" > /dev/null
cat > libs.c <<'X'
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <string.h>
#include <uuid/uuid.h>
extern int _dyld_get_shared_cache_uuid(uuid_t); extern const char *dyld_shared_cache_file_path(void);
int main(int argc, char **argv) {
	uuid_t u; char t[40] = "none"; if (_dyld_get_shared_cache_uuid(u)) uuid_unparse(u, t);
	printf("cache %s %s\n", t, dyld_shared_cache_file_path());
	for (int i = 1; i < argc; i++) { void *h = dlopen(argv[i], RTLD_LAZY); const char *e = h ? "" : dlerror(); printf("%s %s %.90s\n", h ? "ok  " : "no  ", strrchr(argv[i], '/') + 1, e); }
	return 0; }
X
cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o libs-test libs.c && codesign -f -s - libs-test
F=/System/Library/Frameworks; L="$F/Foundation.framework/Foundation $F/WebKit.framework/WebKit $F/SwiftUI.framework/SwiftUI $F/SafariServices.framework/SafariServices $F/MapKit.framework/MapKit $F/PDFKit.framework/PDFKit $F/Metal.framework/Metal"
t=hfs-libs-2; HFS=hfsnone DISKS="tools.dmg:ro libs.dmg:ro" BOOT_ARGS="$KCARGS uvm.layers=2" one $t | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put libs-test /private/var/tmp/libs-test
guest $t "chmod 755 /private/var/tmp/libs-test; ls -lad /System/Library/dyld; ls /System/Library/dyld; tail -20 /var/log/*.log /var/run/*.log; mount | grep hfs; cat /var/run/uvm-disks.log /var/run/uvm-layers/0* 2> /dev/null; /private/var/tmp/libs-test $L"
s=$(now); guest $t 'kill -USR1 1'; for i in $(seq 60); do guest $t 'launchctl list > /dev/null' && break; sleep 0.1; done 2> /dev/null; python3 -c "import time; print('== launchd with the libraries of the layer %.2f s after the ask' % (time.time() - $s))"
for i in 1 2; do s=$(now); guest $t "/private/var/tmp/libs-test $L"; python3 -c "import time; print('%.2f s' % (time.time() - $s))"; done
guest $t 'for c in "/Volumes/tools/node --version" "/Volumes/tools/git/bin/git --version" "curl -sS -o /dev/null -w %{http_code} https://github.com" "perl -v" "codesign -f -s - /private/var/tmp/libs-test"; do $c 2>&1 | head -2; done; tail -5 /var/log/uvm-*.log'; down $t
t=hfs-folders-2; HFS=hfsnone DISKS="tools.dmg:ro" BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60
cat > f.sh <<'T'
cd /private/var/tmp; w() { defaults write com.github.uvm.try word "$1" 2>&1; defaults read com.github.uvm.try word 2>&1 | tail -1; }
export __CFPREFERENCES_AVOID_DAEMON=1; echo "without the folder: $(w a)"; mktemp -d -t x; getconf DARWIN_USER_TEMP_DIR
d=/private/var/folders/zz/zyxvpxvq6csfxvn_n0000000000000; mkdir -p $d/0 $d/C $d/T; chmod 755 /private/var/folders/zz $d; chmod 700 $d/0 $d/C $d/T
echo "with it: $(w b)"; mktemp -d -t x; getconf DARWIN_USER_TEMP_DIR; OS_ACTIVITY_DT_MODE=1 defaults write com.github.uvm.try word c 2>&1 | head -8; ls -la /var/root/Library/Preferences
T
sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put f.sh /private/var/tmp/f.sh; guest $t '/bin/bash /private/var/tmp/f.sh'; down $t
