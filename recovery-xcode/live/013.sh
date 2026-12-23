#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; [ -d /tmp/rec/System ] || hdiutil attach -nobrowse -readonly -noverify -owners on -imagekey diskimage-class=CRawDiskImage -mountpoint /tmp/rec BaseSystem.cdr | tail -1
while pgrep -f cmd-12.sh > /dev/null; do sleep 2; done
bash cmd-12.sh
