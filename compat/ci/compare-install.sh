#!/bin/bash
# What Apple's installer adds to its own packages: files of the recovery system
# that none of the packages installdisk.sh unpacks holds. compare-install.sh VERSION
# Runs on Linux.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
ver=$1; d=$(mktemp -d); cd "$d" || exit 1
url=$(python3 -c 'import json,sys; print(next(v for v in json.load(open(sys.argv[1])) if v["version"]==sys.argv[2])["installer"])' "$here/../versions.json" "$ver")
pkgs=$(sed -n 's/^for p in \(BaseSystemBinaries.*\); do$/\1/p' "$here/installdisk.sh")
curl -fsSL -o install.dmg "$url"; ls -l install.dmg; df -h . | tail -1
7z x -y -oa install.dmg > /dev/null 2>&1; rm install.dmg
find a -name '*.hfs' -type f | while read -r f; do 7z x -y -oa "$f" > /dev/null 2>&1; rm -f "$f"; done
p=$(find a -name '*.pkg' -type f | head -1); echo "package: $p"; 7z x -y -ob "$p" > /dev/null 2>&1; rm -rf a
esd=$(find b -name InstallESD.dmg | head -1)
if [ -z "$esd" ]; then
  mkdir c; find b -name 'Payload*' -type f | while read -r f; do case $(file -b "$f") in gzip*) gzip -dc "$f" ;; *) cat "$f" ;; esac | (cd c && cpio -idm --quiet '*InstallESD.dmg' 2> /dev/null); rm -f "$f"; done
  esd=$(find c -name InstallESD.dmg | head -1)
fi
ls -l "$esd"; 7z x -y -oe "$esd" > /dev/null 2>&1; rm -rf b c
find e -name '*.hfs' -type f | while read -r f; do 7z x -y -oe "$f" > /dev/null 2>&1; rm -f "$f"; done
P=$(dirname "$(find e -name Essentials.pkg | head -1)"); echo "packages in $P"
: > have.txt
for n in $pkgs; do
  [ -f "$P/$n.pkg" ] || continue
  rm -rf x; 7z x -y -ox "$P/$n.pkg" > /dev/null 2>&1
  find x -name 'Payload*' -type f | while read -r f; do case $(file -b "$f") in gzip*) gzip -dc "$f" ;; *) cat "$f" ;; esac | cpio -it --quiet 2> /dev/null; done | sed 's|^\./||' > "$n.txt"
  echo "$n: $(wc -l < "$n.txt") entries"; cat "$n.txt" >> have.txt
  if [ ! -s "$n.txt" ]; then
    find x -maxdepth 3 | head -20; b=$(find x -name Bom -type f | head -1)
    [ -n "$b" ] && { mkdir -p boms; cp "$b" "boms/$n"; echo "$n: no files of its own, a list of $(strings -n 2 "$b" | wc -l) names"; }
  fi
  mkdir -p scripts; find x -name 'Scripts*' -type f | head -1 | while read -r f; do case $(file -b "$f") in gzip*) gzip -dc "$f" ;; *) cat "$f" ;; esac | (mkdir -p "scripts/$n" && cd "scripts/$n" && cpio -idm --quiet 2> /dev/null); done
done
sort -u have.txt -o have.txt; wc -l have.txt
rm -rf e x; mkdir r; python3 "$here/fetch.py" "$ver" r; (cd r && dmg2img -s recovery.dmg recovery.raw; rm recovery.dmg; 7z x -y -oo recovery.raw > /dev/null 2>&1; rm recovery.raw; find o -name '*.hfs' -type f | while read -r f; do 7z x -y -oi "$f" > /dev/null 2>&1; rm "$f"; done)
root=$(dirname "$(find r -maxdepth 5 -type d -name sbin | grep -v usr | head -1)"); echo "recovery root $root"
(cd "$root" && find bin sbin usr System private -not -type d) | sort -u > rec.txt; wc -l rec.txt
comm -13 have.txt rec.txt > missing.txt; echo "== in recovery, in no package: $(wc -l < missing.txt)"
cut -d/ -f1-4 missing.txt | sort | uniq -c | sort -rn | head -40
echo "== the important ones"; grep -E '^(bin|sbin|usr/(bin|sbin|libexec|lib)|private/etc|System/Library/(LaunchDaemons|CoreServices/[^/]*$))' missing.txt | head -300
for b in boms/*; do [ -f "$b" ] || continue; echo "== $b names"
  for k in com.apple.kextd.plist com.apple.configd.plist com.apple.syslogd.plist com.apple.install.cd.plist rc.cdrom rc.install boot.efi SystemVersion.plist passwd 'Dont Steal Mac OS X.kext' 'OS X Utilities.app'; do strings -n 2 "$b" | grep -qF "$k" && echo "lists $k" || echo "leaves out $k"; done; done
echo "== kernel extensions no package holds"; grep -oE '^System/Library/Extensions/[^/]*' missing.txt | sort | uniq -c | sort -rn | head -150
echo "== key files in the packages"
for k in usr/libexec/kextd usr/libexec/configd usr/sbin/syslogd usr/libexec/opendirectoryd usr/sbin/notifyd usr/sbin/securityd usr/sbin/diskarbitrationd private/etc/passwd System/Library/LaunchDaemons/com.apple.kextd.plist System/Library/LaunchDaemons/com.apple.configd.plist System/Library/Extensions/Dont\ Steal\ Mac\ OS\ X.kext/Contents/Info.plist; do
  grep -qxF "$k" have.txt && echo "have $k ($(grep -lxF "$k" [A-Z]*.txt | tr '\n' ' '))" || echo "LACK $k"; done
echo "== package scripts"; find scripts -type f | head -60
for s in scripts/*/postflight scripts/*/postinstall scripts/*/preflight; do [ -f "$s" ] && { echo "--- $s"; head -c 6000 "$s"; }; done 2> /dev/null | head -400
exit 0
