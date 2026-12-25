# A layer with the host's whole library cache: launchd's hand-over makes the kernel take it, by a pivot of process 1 itself. The cache is copied straight into the disk, a file at a time: 240 lost its Mac while it was copied twice.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; . "$W/vmm/live/bases.sh"; base hfsquick code; HFS=hfsquick
C=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; sw_vers -buildVersion
if [ ! -f libs.done ]; then
  hdiutil create -quiet -ov -size 5200m -fs HFS+ -volname libs -layout GPTSPUD -type UDIF libs.dmg; mkdir -p lm; hdiutil attach -nobrowse -owners on -mountpoint "$PWD/lm" libs.dmg > /dev/null
  for f in $C/dyld_shared_cache_x86_64h*; do case $f in *.map | *.symbols | *.atlas) ;; *) sudo cp "$f" lm/; sync; sleep 2;; esac; done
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
t=hfs-libs-4; DISKS=libs.dmg:ro BOOT_ARGS="$KCARGS uvm.layers=1" one $t | cut -c1-60; sudo python3 "$B/uvmctl.py" --vsock "vm-$t" put libs-test /private/var/tmp/libs-test
guest $t "chmod 755 /private/var/tmp/libs-test; machine; arch; sysctl hw.optional.avx2_0 hw.cpusubtype hw.optional.bmi2 vm.shared_region_trace_level vm.shared_region_version; sysctl -a | grep -i shared_region"
s=$(now); guest $t 'kill -USR1 1'; for i in $(seq 80); do guest $t 'launchctl list > /dev/null' > one.txt 2>&1 && break; tail -1 one.txt; sleep 0.1; done; python3 -c "import time; print('== launchd %.2f s after the ask' % (time.time() - $s))"
guest $t "/private/var/tmp/libs-test $L; sysctl -a | grep -i shared_region" | cut -c1-260; tail -5 "vm-$t/serial.log"; down $t
