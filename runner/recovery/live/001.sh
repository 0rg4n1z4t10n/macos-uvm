# 001: what the runner needs that Recovery lacks: libraries (static), tools,
# users, certificates, launchd jobs; then start it in a Recovery chroot.
# Lists names only; no Apple file contents go into this log.
set -x
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
sw_vers; date -u
"$VMM/ci/get-basesystem.sh"
"$R/layer.sh" "$OUT/layer" || exit 1
mkdir -p /tmp/rec
hdiutil attach -nobrowse -readonly -noverify -owners on -imagekey diskimage-class=CRawDiskImage -mountpoint /tmp/rec BaseSystem.cdr | tail -2
set +x
python3 "$R/ci/missing.py" /tmp/rec /tmp/rec/System/Library/dyld/dyld_shared_cache_x86_64.map miss \
  runner="$OUT/layer/actions-runner/bin" node20="$(ls -d "$OUT"/layer/actions-runner/externals/node20*/bin/node | head -1)" \
  node24="$(ls -d "$OUT"/layer/actions-runner/externals/node24*/bin/node | head -1)" git="$OUT/layer/git"
for f in miss-*.txt; do echo "== $f"; cat "$f"; done
echo "== tools"
for t in bash sh zsh env git tar gzip gunzip bzip2 xz zstd unzip zip curl shasum openssl jq perl python3 ruby ssh sudo id whoami uname sw_vers hostname ps kill pkill ln sed awk grep find xargs mktemp chmod du df security codesign hdiutil ditto rsync make; do
  p=""; for d in bin usr/bin sbin usr/sbin usr/local/bin; do [ -e "/tmp/rec/$d/$t" ] && p=/$d/$t && break; done; echo "$t: ${p:-missing}"
done
echo "== users in the data template"
ls /tmp/rec/System/Library/Templates/Data/private/var/db/dslocal/nodes/Default/users 2>/dev/null | tr '\n' ' '; echo
echo "== certificates"
ls /tmp/rec/System/Library/Keychains/ 2>&1; ls /tmp/rec/System/Library/Security/Certificates.bundle/Contents/Resources 2>&1 | head -5
ls /tmp/rec/private/etc/ssl /tmp/rec/System/Library/Templates/Data/private/etc/ssl 2>&1 | head
echo "== launchd jobs the runner may rely on"
ls /tmp/rec/System/Library/LaunchDaemons | grep -E -i 'trustd|mDNS|configd|securityd|opendirectoryd|notifyd|diskarbitration|syslogd|logd|sysmond|timed|ntp|coreservices|lsd|networkd|symptoms|nesessionmanager' | tr '\n' ' '; echo
hdiutil detach /tmp/rec > /dev/null

echo "== layer disk"
rm -rf datadir; mkdir datadir; ditto layer datadir; touch datadir/uvm-session
hdiutil create -quiet -fs JHFS+ -volname uvmdata -size 8g -layout GPTSPUD -format UDTO -srcfolder datadir data && ls -la data.cdr
echo "== chroot: Recovery's files with this Mac's kernel and services"
cp -c BaseSystem.cdr chroot.cdr
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage chroot.cdr | awk 'NR==1 {print $1}')
cont=$(diskutil info "$(diskutil list "$disk" | awk '/Apple_APFS/ {print $NF; exit}')" | awk '/APFS Container:/ {print $NF}')
vol=$(diskutil list "$cont" | awk '/Base System/ {print $NF; exit}')
d=/tmp/uvm-rr; mkdir -p "$d"; sudo mount -t apfs -o nobrowse,owners "/dev/$vol" "$d" || exit 1
sudo ditto "$d/System/Library/Templates/Data" "$d/System/Volumes/Data"
sudo mount -t devfs devfs "$d/dev"
ldisk=$(hdiutil attach -nobrowse -noverify -nomount data.cdr | awk '/Apple_HFS/ {print $1; exit}')
sudo mkdir -p "$d/Volumes/uvmdata"; sudo mount -t hfs "$ldisk" "$d/Volumes/uvmdata"
cat > chk.sh <<'C'
. /Volumes/uvmdata/runner-env.sh; cd /Volumes/uvmdata/actions-runner
echo "-- Runner.Listener --version"; ./bin/Runner.Listener --version; echo "rc=$?"
for n in externals/node*/bin/node; do echo "-- $n"; $n -e 'console.log(process.version, process.arch, require("tls").rootCertificates.length + " root certs")'; echo "rc=$?"; done
echo "-- git"; git --version; git init -q /Volumes/uvmdata/tmp/gt && echo "git init ok"
echo "-- config.sh --help"; ./config.sh --help 2>&1 | head -5; echo "rc=$?"
echo "-- Runner.Worker"; ls -la bin/Runner.Worker
C
sudo cp chk.sh "$d/Volumes/uvmdata/chk.sh"
sudo chroot "$d" /bin/bash /Volumes/uvmdata/chk.sh 2>&1 | cut -c1-200
sudo umount "$d/Volumes/uvmdata" "$d/dev"; sudo umount "$d"; hdiutil detach "$disk" > /dev/null; hdiutil detach "$ldisk" > /dev/null 2>&1
rm -f chroot.cdr
echo "001 done"
