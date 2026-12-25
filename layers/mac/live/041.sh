# Session 4: what failed in session 3 (run 51778248213, results in docs/apps.md). First, why Java draws no text: the fonts and font services that recovery has.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cc homebrew node go ruby || exit 1
mounted() { local dev vol; dev=$(limit 60 hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage base/BaseSystem.cdr | awk 'NR==1 {print $1}')
  vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}'); mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" mnt; "$@"; sudo umount mnt; limit 60 hdiutil detach "$dev" > /dev/null; }
look() { ls mnt/System/Library/Fonts mnt/System/Library/Fonts/Supplemental mnt/Library/Fonts 2>&1 | head -80 | tr '\n' ' '; echo; du -sh mnt/System/Library/Fonts
  grep -il "font" mnt/System/Library/LaunchDaemons/* mnt/System/Library/LaunchAgents/*; find mnt/System mnt/usr -iname '*fontd*' -o -iname '*FontServices*' 2> /dev/null | head
  for p in mnt/System/Library/Launch*/*font*; do echo "== $p"; plutil -convert xml1 -o - "$p" | grep -E "key|string" | tr -d '\t\n'; echo; done; }
mounted look
cc -O1 -w -arch x86_64 -mmacosx-version-min=11.0 -o fonts "$L/mac/probe/fonts.c" -framework CoreFoundation -framework CoreGraphics -framework CoreText && ./fonts || exit 1
cp "$(find /Library/Ruby /usr/share /System/Library/Fonts -name 'Geneva.ttf' -o -name 'NewYork.ttf' 2> /dev/null | head -1)" own.ttf
start look basics && { for f in fonts own.ttf; do uc put "$f" "/Volumes/uvmwork/$f"; done
  uc exec --timeout 60 -- /bin/bash -c 'cd /Volumes/uvmwork; chmod 755 fonts; ls /System/Library/Fonts | wc -l; ./fonts own.ttf; echo "status $?"'; }
stop
