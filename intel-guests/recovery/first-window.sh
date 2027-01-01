#!/bin/bash
# first-window.sh VERSION: which programs bring up the first window of an Intel recovery and what they ask for, by the names and messages in them. On Linux; runs and keeps nothing of Apple's.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cd "$work"
"$here/fetch.sh" "$1" base.dmg && dmg2img -s base.dmg base.img && rm base.dmg
7z x -y -oparts base.img > /dev/null 2>&1 || true; rm base.img
volume=$(find parts -type f -size +500M | head -1)
[ -z "$volume" ] || { 7z x -y -osystem "$volume" > /dev/null 2>&1 || true; }
root=$(find . -type d -path '*System/Installation' | head -1); root=${root%/System/Installation}
echo "== lines about the first window in the start scripts"
grep -nE 'Chooser|prev-lang|nvram|Utilities|LAUNCH|progress' "$root"/etc/rc.* "$root"/private/etc/rc.* 2> /dev/null | cut -c1-220 | sort -u | head -60
p="$root/System/Library/CoreServices/Language Chooser.app/Contents/MacOS/Language Chooser"
echo "== Language Chooser: its messages and names about devices, languages and waiting"
strings -n 5 "$p" | grep -iE 'blue|\bBT|prev-lang|LCA|ambiguous|model|MacBook|keyboard|mouse|pointing|HID|skip|hint|boot-args|seconds|state|laptop|battery|desktop|arg' | sort -u | cut -c1-200 | head -260
echo "== what it links"; strings -n 5 "$p" | grep -E '^/System|^/usr' | sort -u | head -60
echo "== launchd's jobs"
find "$root/System/Library" "$root/usr" "$root/private/etc" -path '*xpc*' -name '*launchd*' -o -name 'com.apple.xpc.launchd*' -o -name 'launchd*.plist' 2> /dev/null | cut -c1-160 | head -20
ls "$root/System/Library/LaunchDaemons" "$root/System/Library/LaunchAgents" 2>&1 | wc -l
python3 - "$root/System/Library/LaunchDaemons" <<'END'
import pathlib, plistlib, sys
for p in sorted(pathlib.Path(sys.argv[1]).iterdir()):
    if any(w in p.name for w in ("indowServer", "install", "Install", "bluetooth", "hidd", "kextd")):
        d = plistlib.loads(p.read_bytes())
        print(p.name, {k: (sorted(v) if k == "MachServices" else v) for k, v in d.items() if k in ("Label", "ProgramArguments", "Program", "RunAtLoad", "KeepAlive", "MachServices", "LimitLoadToSessionType")})
END
for f in System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal bin/sleep bin/ps bin/bash usr/bin/id usr/bin/uname usr/bin/sort usr/bin/grep usr/bin/perl usr/bin/plutil usr/libexec/PlistBuddy usr/bin/od usr/bin/head usr/sbin/screencapture usr/bin/open bin/launchctl; do [ -e "$root/$f" ] && printf '%s ' "$f" || printf '(no %s) ' "$f"; done; echo
echo "== what the power drivers wait for"
python3 - "$root/System/Library/Extensions" <<'END'
import pathlib, plistlib, sys
for p in sorted(pathlib.Path(sys.argv[1]).rglob("Info.plist")):
    if any(w in str(p) for w in ("PlatformPlugin", "IntelCPUPowerManagement", "Dont Steal", "AppleSMC.kext", "IONDRVSupport", "AppleACPICPU", "AppleGraphicsControl")):
        try: d = plistlib.loads(p.read_bytes())
        except Exception: continue
        for n, k in d.get("IOKitPersonalities", {}).items():
            print(p.parent.parent.name, "|", n, {a: b for a, b in k.items() if a in ("IOClass", "IOProviderClass", "IOPropertyMatch", "IOResourceMatch", "IONameMatch", "IOMatchCategory", "IOProbeScore", "IOPCIClassMatch")})
END
for k in ACPI_SMC_PlatformPlugin X86PlatformPlugin; do
  echo "-- $k"; f=$(find "$root/System/Library/Extensions" -type f -path "*$k.kext/Contents/MacOS/*" | head -1)
  strings -n 5 "$f" | grep -iE 'plugin-type|waitFor|timed|Management|legacy|board|boot-arg|_DSM|csr' | sort -u | cut -c1-160 | head -40
done
