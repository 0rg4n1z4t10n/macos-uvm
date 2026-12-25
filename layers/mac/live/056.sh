# CocoaPods with a cc that refuses symbols which exist nowhere. Before it, which of Apple's services an app needs to register.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare git cocoapods || exit 1
dev=$(limit 60 hdiutil attach -nobrowse -noverify -nomount -readonly -imagekey diskimage-class=CRawDiskImage base/BaseSystem.cdr | awk 'NR==1 {print $1}'); vol=$(python3 "$W/vmm/recovery/volumes.py" "$dev" | awk -F'\t' '$2 != "Preboot" {print $1; exit}'); mkdir -p mnt
sudo mount -t apfs -o rdonly,nobrowse "/dev/$vol" mnt; (cd mnt/System/Library; ls LaunchDaemons LaunchAgents | tr '\n' ' '; echo; for f in LaunchDaemons/*launchservicesd* LaunchDaemons/*coreservicesd* LaunchDaemons/*WindowServer* LaunchDaemons/*.lsd.* LaunchDaemons/*CodeSigningHelper*; do [ -f "$f" ] && { echo "== $f"; plutil -convert json -o - "$f" | cut -c1-900; echo; }; done)
sudo umount mnt; limit 60 hdiutil detach "$dev" > /dev/null
round pods git basics cocoapods
summary
