# All cuts together on the OpenCore path: serial off, unpacked library cache, fast firmware; against serial off alone and against serial off with the unpacked cache. Five boots each, order rotated.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
rm -rf bins; git clone -q --depth 1 -b vmm-logs/bins-0e4031d39ef1-49c0777b81f8 "https://github.com/$GITHUB_REPOSITORY" bins; ls bins bins/oc
image plain BOOT_ARGS=serial=0
image dyld UNCOMPRESS=System/Library/dyld BOOT_ARGS=serial=0
fast=(FW="$OUT/bins" OSXKVM="$OUT/bins/oc" FWNAME=BHYVE-min)
t() { case $1 in quiet) boot plain quiet-$2 BOOT_ARGS=serial=0 ;; dyld) boot dyld dyld-$2 BOOT_ARGS=serial=0 ;; all) boot dyld all-$2 BOOT_ARGS=serial=0 "${fast[@]}" ;; fw) boot plain fw-$2 BOOT_ARGS=serial=0 "${fast[@]}" ;; esac; [ -s vm/ready.json ] || { echo "$1-$2: $(wc -c < vm/serial.log) bytes of serial output"; tail -3 vm/vmm.err; }; }
t all 1; grep -a -c . vm/serial.log; tail -5 vm/vmm.err
for k in fw quiet dyld; do t $k 1; done
for k in dyld all fw quiet; do t $k 2; done; for k in quiet dyld all fw; do t $k 3; done; for k in fw quiet dyld all; do t $k 4; done; for k in all fw quiet dyld; do t $k 5; done
