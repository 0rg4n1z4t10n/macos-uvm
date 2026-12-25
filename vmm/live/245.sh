# Why launchd takes long with the full library cache from a layer (243: 8.7 s; 245 on a slow Mac, lost before the rest: 27.8 and 13.3 s against 3.4 and 6.8 with the base's). full: Apple's signature, some 36 MB for the 4.6 GB. small: ours, for the code only, 16 MB (resign.py). none: a page of it for each file and the kernel's check of the cache off for good, which only shows what the signature costs. base: without the layer.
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
go() { # VARIANT ROUND
  local v=$1 t=hfs-$1-$2 d="" a="" i s m e
  [ $v = base ] || { d=libs.dmg:ro; a=" uvm.layers=1"; }
  DISKS=$d BOOT_ARGS="$KCARGS$a" one $t | grep ROW | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put libs-test /private/var/tmp/libs-test; guest $t "chmod 755 /private/var/tmp/libs-test"
  s=$(now); guest $t 'kill -USR1 1; /usr/bin/true'; for i in $(seq 200); do guest $t 'launchctl list > /dev/null' > one.txt 2>&1 && break; sleep 0.05; done; m=$(now); guest $t "/private/var/tmp/libs-test $F/WebKit.framework/WebKit" | cut -c1-100; e=$(now)
  python3 -c "print('LAUNCHD $v $2: %.2f s after the ask (asked $i times), WebKit %.2f s later' % ($m - $s, $e - $m))"; down $t; rm -f "vm-$t/boot.kc"
}
sign() { hdiutil attach -nobrowse -owners on -mountpoint "$PWD/lm" libs.dmg > /dev/null; sudo env CACHE_HASHES=$1 python3 "$W/vmm/recovery/resign.py" "$PWD"/lm/dyld_shared_cache_x86_64h* | sed 's/.*lm.//' | cut -c1-80; hdiutil detach "$PWD/lm" > /dev/null; cat libs.dmg > /dev/null; }
cat libs.dmg > /dev/null; go full 0; go base 0; go full 1
sign code; go small 0; go base 1; go small 1
export UVM_VMM_CACHE_LATER=0 UVM_VMM_SET="vm_page_bucket_count=131072,preheat_min_bytes=32768:262144,cs_system_enforcement_enable=1:0"; sign later; go none 0; go base 2; go none 1; grep -h cs_system vm-hfs-none-1/vmm.err
