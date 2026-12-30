#!/bin/bash
# one-app.sh: the files of full/one-app come out of the program's text as they went in, and open.sh knows its app by name and by folder. launchd and the app register are stand-ins.
set -euo pipefail
cd "$(dirname "$0")/.."; here=$PWD t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
sed -n '/^{ echo .one_app() {/,/full-inside.inc$/p' build.sh | sed "s#\$out#$t#" > "$t/make.sh"; bash "$t/make.sh"
sed 's/^"//; s/\\n"$//; s/\\"/"/g; s/\\\\/\\/g' "$t/full-inside.inc" > "$t/inside.sh"
bash -n "$t/inside.sh"
mkdir "$t/vm" "$t/bin" "$t/Some App.app" "$t/Some App.app/Contents"; touch "$t/Some App.app/Contents/Info.plist"
sed "s#^cd /private/tmp .*#cd $t/vm#" "$t/inside.sh" > "$t/there.sh"; echo one_app >> "$t/there.sh"; bash "$t/there.sh"
for f in full/quick-login.sh full/one-app/*.sh full/one-app/*.txt; do bash -n "$f" 2> /dev/null || [ "${f##*.}" = txt ]; cmp "$f" "$t/vm/${f##*/}"; done
sed "s#/private/tmp#$t#" full/one-app/open.sh > "$t/open.sh"
for p in launchctl killall sleep; do printf '#!/bin/sh\nexit 0\n' > "$t/bin/$p"; done
printf '#!/bin/sh\n[ -e "$6" ] || { echo "no file"; exit 1; }\necho org.example.some\n' > "$t/bin/plutil"
printf '#!/bin/sh\n[ "$1" = front ] && echo ASN:0x0-0x7: && exit\necho "\\"LSDisplayName\\"=\\"Some App\\"\n\\"CFBundleIdentifier\\"=\\"org.example.some\\""\n' > "$t/bin/lsappinfo"
chmod +x "$t"/bin/*; export PATH="$t/bin:$PATH"
bash "$t/open.sh" 501 "$t/Some App.app"; bash "$t/open.sh" 501 "Some App"
if bash "$t/open.sh" 501 "Some"; then exit 1; fi
grep -q "<string>Some</string>" "$t/dev.uvm.app.plist"
echo "one app's files are whole, and it is found in front by name and by folder"
