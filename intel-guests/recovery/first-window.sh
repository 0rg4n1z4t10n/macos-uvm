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
echo "== launchd's job cache"; f="$root/System/Library/xpc/launchd.plist"; ls -l "$f"; head -c 60 "$f" | tr -c '[:print:]' ' '; echo
python3 - "$f" <<'END'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
print({k: len(v) if hasattr(v, "__len__") else v for k, v in d.items()})
j = d.get("LaunchDaemons", {})
print(len(j), "jobs;", " ".join(sorted(k.rsplit("/", 1)[1][:-6] for k in j)))
for k in j:
    if "indowServer" in k or "rc." in k or "install.cd" in k: print(k, {a: b for a, b in j[k].items() if a in ("Label", "ProgramArguments", "Program", "RunAtLoad", "KeepAlive", "MachServices")})
END
ls "$root"/usr/bin/{perl,plutil,python} "$root/usr/libexec/PlistBuddy" "$root"/bin/ "$root/System/Library/LaunchAgents" 2>&1 | tr '\n' ' '
