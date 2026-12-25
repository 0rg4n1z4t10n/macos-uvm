# 248 again: a program that ran before the switch can't reach launchd, nor can those it starts. So: how long programs started across the switch take, when launchd's agent says it is ready, and launchctl through that one. base first, then the full library cache with Apple's signature and with ours for the code only.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; HFS=hfslater
cat > watch.pl <<'X'
$| = 1; sub now { my $b = pack("q2", 0, 0); syscall(116, $b, 0); my ($s, $u) = unpack("ql", $b); $s + $u / 1e6 } sub nap { select(undef, undef, undef, 0.02) }
my $t = now(); my $n = 0; printf "asked at %.3f\n", $t; kill "USR1", 1;
while (now() - $t < 12) { $n++; my $s = now(); system("/usr/bin/true"); my $e = now(); printf "  a program from %.2f to %.2f s\n", $s - $t, $e - $t if $e - $s > 0.15; nap() }
print "$n programs\n"
X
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
go() { # VARIANT ROUND
  local v=$1 t=hfs-$1-$2 d="" a="" f
  [ $v = base ] || { d=libs.dmg:ro; a=" uvm.layers=1"; }
  DISKS=$d BOOT_ARGS="$KCARGS$a" one $t | grep ROW | cut -c1-60; for f in libs-test watch.pl; do sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put $f /private/var/tmp/$f; done; guest $t "chmod 755 /private/var/tmp/libs-test; date +%s; launchctl help > /dev/null 2>&1"
  sudo python3 "$B/uvmctl.py" --vsock "vm-$t" wait-ready --timeout 60 -- /bin/launchctl list > again.txt 2>&1 & w=$!; sleep 0.6
  local c0=$(now) g=$(guest $t "perl -e 'syscall(116, \$b = pack(\"q2\", 0, 0), 0); my (\$s, \$u) = unpack(\"ql\", \$b); print \$s + \$u / 1e6'") c1=$(now)
  echo "SWITCH $v $2"; guest $t "perl /private/var/tmp/watch.pl" | tee watch.txt; wait $w; python3 - "$c0" "$g" "$c1" <<'P'
import json, re, sys
c0, g, c1 = map(float, sys.argv[1:]); ahead = (c0 + c1) / 2 - g
asked = float(re.search(r"asked at (\S+)", open("watch.txt").read())[1]); rows = [json.loads(l) for l in open("again.txt") if l.startswith("{")]
print("NEW AGENT ready %.2f s after the ask (within %.2f), launchctl's answer %.2f s after that" % (rows[0]["host_time"] - ahead - asked, (c1 - c0) / 2, rows[1]["command_ms"] / 1000) if len(rows) > 1 else open("again.txt").read()[:300])
P
  s=$(now); guest $t "/private/var/tmp/libs-test $F/WebKit.framework/WebKit" | tail -1; python3 -c "import time; print('WEBKIT %.2f s' % (time.time() - $s))"
  down $t; rm -f "vm-$t/boot.kc"
}
sudo -n python3 "$W/vmm/hosts/others.py"
go base 0; go base 1; go base 2
rm -f libs.dmg libs.done
C=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; sw_vers -buildVersion
if [ ! -f libs.done ]; then
  hdiutil create -quiet -ov -size 5200m -fs HFS+ -volname libs -layout GPTSPUD -type UDIF libs.dmg; mkdir -p lm; hdiutil attach -nobrowse -owners on -mountpoint "$PWD/lm" libs.dmg > /dev/null
  for f in $C/dyld_shared_cache_x86_64h*; do case $f in *.map | *.symbols | *.atlas) ;; *) sudo cp "$f" lm/; sync;; esac; done
  echo '{"order": 10, "mount": "/System/Library/dyld", "libraries": true}' | sudo tee lm/uvm-layer.json > /dev/null; sudo chown -R 0:0 lm; ls -la lm | head -12; hdiutil detach "$PWD/lm" > /dev/null && touch libs.done
fi
cat libs.dmg > /dev/null; go full 0; go full 1; go base 3; sudo -n python3 "$W/vmm/hosts/others.py"
hdiutil attach -nobrowse -owners on -mountpoint "$PWD/lm" libs.dmg > /dev/null; sudo env CACHE_HASHES=code python3 "$W/vmm/recovery/resign.py" "$PWD"/lm/dyld_shared_cache_x86_64h* | wc -l; hdiutil detach "$PWD/lm" > /dev/null
cat libs.dmg > /dev/null; go small 0; go small 1; go small 2
