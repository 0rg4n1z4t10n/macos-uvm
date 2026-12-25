# Copying Apple's files into the base with one, two and four threads and no hashes, from Apple's image as it lies on the Recovery volume; two rounds.
W=$GITHUB_WORKSPACE B=$W/vmm/ci H=$W/vmm/hostbase; mkdir -p "$H/build"; touch "$H/build/no-sums"
dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}'); src=$(sudo find "$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')" -maxdepth 3 -name BaseSystem.dmg | head -1); ls -l "$src"
base() { # NAME COPIERS
  local d v t=$SECONDS; sync; sudo purge
  d=$(sudo hdiutil attach -nobrowse -noverify -nomount -readonly "$src" | awk 'NR==1 {print $1}'); v=$(sudo python3 "$W/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
  mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$v" "$PWD/mnt" || return
  sudo env HOSTFS_COPIERS="$2" ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" "$H/hostbase.sh" image "$1" recovery | cut -c1-110
  sudo umount "$PWD/mnt"; sudo hdiutil detach "$d" > /dev/null; echo "BASE $1: $((SECONDS - t)) s from attaching"; sudo shasum "$1/disk.img"; sudo rm -rf "$1"
}
t=$SECONDS; rm -f BaseSystem.cdr; "$B/get-basesystem.sh"; echo "TOOK $((SECONDS - t)) s: get-basesystem.sh"; ls -l BaseSystem.cdr; [ -d /Volumes/Recovery ] || sudo diskutil mount -mountOptions nobrowse,rdonly "$dev"
base c1-1 1; base c2-1 2; base c4-1 4; base c4-2 4; base c2-2 2; base c1-2 1
