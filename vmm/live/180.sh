# Whether a hardened program is killed when it uses a page of the library cache without a hash: loads 40 libraries, hardened and not, in an image whose signature in two parts never gets its second (never), and with it (whole).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"; declare -F mounted > /dev/null || eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
[ -f hfslater/disk.img ] || CACHE_HASHES=later mounted hfsimage hfslater
cp "$W/vmm/guest/build/signed" signed; cp signed hard; codesign -f -s - -o runtime hard; cp signed kill; codesign -f -s - -o runtime,hard,kill kill
libs=$(for l in AppKit CoreData WebKit JavaScriptCore Security CoreImage CoreMedia AVFoundation QuartzCore Metal Vision MapKit Contacts EventKit CoreML SceneKit SpriteKit GameKit PDFKit Quartz CoreText CoreAudio AudioToolbox CoreBluetooth CoreLocation CloudKit CryptoKit NaturalLanguage Network Photos StoreKit SwiftUI Combine LocalAuthentication OpenGL OpenCL IOKit DiskArbitration ImageIO Accelerate; do printf '/System/Library/Frameworks/%s.framework/%s ' $l $l; done)
for v in never whole; do
  a="cs_enforcement_disable=1"; [ $v = whole ] || a="$a uvm.warm=159 uvm.hold=0"; t=hfs-hard-$v; HFS=hfslater BOOT_ARGS="$KCARGS $a" one $t | cut -c1-60
  for f in signed hard kill; do sudo python3 "$B/uvmctl.py" --vsock vm-$t put $f /tmp/$f; done
  for f in signed hard kill; do echo "== $v, $f"; guest $t "chmod 755 /tmp/$f; /tmp/$f -l $libs 2>&1 | tail -4; /tmp/$f -l $libs > /dev/null 2>&1; echo status \$?"; done; down $t
done
