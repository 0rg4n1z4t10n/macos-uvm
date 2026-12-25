# How long launchd takes with the full library cache from a layer (243: 8.7 s, one start, a disk just written) and without it, in turns, three starts each; what the first program then takes.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfslater; HFS=hfslater
C=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; sw_vers -buildVersion
if [ ! -f libs.done ]; then
  hdiutil create -quiet -ov -size 5200m -fs HFS+ -volname libs -layout GPTSPUD -type UDIF libs.dmg; mkdir -p lm; hdiutil attach -nobrowse -owners on -mountpoint "$PWD/lm" libs.dmg > /dev/null
  for f in $C/dyld_shared_cache_x86_64h*; do case $f in *.map | *.symbols | *.atlas) ;; *) sudo cp "$f" lm/; sync;; esac; done
  echo '{"order": 10, "mount": "/System/Library/dyld", "libraries": true}' | sudo tee lm/uvm-layer.json > /dev/null; sudo chown -R 0:0 lm; ls -la lm | head -12; hdiutil detach "$PWD/lm" > /dev/null && touch libs.done
fi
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
cat libs.dmg > /dev/null
for r in 0 1 2; do for v in full base; do
  t=hfs-$v-$r; d=""; a=""; [ $v = base ] || { d=libs.dmg:ro; a=" uvm.layers=1"; }
  DISKS=$d BOOT_ARGS="$KCARGS$a" one $t | grep ROW | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put libs-test /private/var/tmp/libs-test; guest $t "chmod 755 /private/var/tmp/libs-test"
  s=$(now); guest $t 'kill -USR1 1'; for i in $(seq 200); do guest $t 'launchctl list > /dev/null' > one.txt 2>&1 && break; sleep 0.05; done; e=$(now); guest $t "/private/var/tmp/libs-test $F/WebKit.framework/WebKit" | cut -c1-100
  python3 -c "import time; print('LAUNCHD $v $r %.2f s after the ask, then WebKit in %.2f s' % ($e - $s, time.time() - $e))"; down $t; rm -f "vm-$t/boot.kc"
done; done; memory_pressure | tail -1
