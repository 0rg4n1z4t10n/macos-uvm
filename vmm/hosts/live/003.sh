cd vm; pgrep -fl uvm-vmm-core
ls -la rec *.cdr; hdiutil imageinfo rec/*.dmg | grep -iE "format|partition-|error" | head -20
[ -s BaseSystem.cdr ] || hdiutil convert rec/*.dmg -format UDTO -o BaseSystem
ls -la BaseSystem.cdr; hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr
d=$(hdiutil info | awk '/image-path/ {i=$0} /^\/dev\/disk/ && i ~ /BaseSystem/ {print $1; exit}'); echo "disk $d"
python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d"; echo "volumes.py exit $?"
diskutil list "$d"; diskutil apfs list 2>&1 | head -60; diskutil list -plist "$d" | head -60; ioreg -r -c AppleAPFSVolume -l | grep -E "BSD Name|FullName" | head -20
hdiutil detach "$d"
