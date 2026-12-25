# Where the time of a session's preparation goes: Apple's image copied and converted, or used as it is; and the base made from it with its files hashed one after the other or four at once.
W=$GITHUB_WORKSPACE B=$W/vmm/ci H=$W/vmm/hostbase
took() { local t=$SECONDS; "$@"; echo "TOOK $((SECONDS - t)) s: $*" | cut -c1-150; }
ls -la "$W/vmm/hv/build/uvm-vmm-core"; took make -s -C "$W/vmm/hv" 2>&1 | tail -3; took make -s -C "$W/vmm/guest" 2>&1 | tail -3; took make -s -C "$H"
sudo mdutil -a -i off > /dev/null 2>&1
dev=$(diskutil list | awk '/Recovery/ {print $NF; exit}'); sudo diskutil mount -mountOptions nobrowse,rdonly "$dev"
src=$(sudo find "$(diskutil info "$dev" | awk -F': *' '/Mount Point/ {print $2}')" -maxdepth 3 -name BaseSystem.dmg | head -1); sudo ls -l "$src"
took sudo cp "$src" base.dmg; sudo chown "$USER" base.dmg; took hdiutil convert -quiet base.dmg -format UDTO -o BaseSystem; ls -l base.dmg BaseSystem.cdr; hdiutil imageinfo base.dmg | grep -E "Format|Total"
VMM_CORE=/usr/bin/true took "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; ls -l kit
base() { # NAME IMAGE HOW-MANY-AT-ONCE [ATTACH-OPTIONS]: from attaching to the finished folder
  local name=$1 image=$2 n=$3 d v t=$SECONDS; shift 3; sync; sudo purge
  sed "s/-P \"[^\"]*\"[^ ]*/-P $n/" "$H/hostbase.sh" > "$H/hostbase-$n.sh"; grep -c -- "-P $n" "$H/hostbase-$n.sh"; chmod +x "$H/hostbase-$n.sh"
  d=$(hdiutil attach -nobrowse -noverify -nomount -readonly "$@" "$image" | awk 'NR==1 {print $1}'); v=$(python3 "$W/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 != "Preboot" {print $1; exit}')
  mkdir -p mnt; sudo mount -t apfs -o rdonly,nobrowse "/dev/$v" "$PWD/mnt"
  sudo env ROOT="$PWD/mnt" KERNEL="$PWD/kit/boot.kc" "$H/hostbase-$n.sh" image "$name" recovery | cut -c1-110
  sudo umount "$PWD/mnt"; hdiutil detach "$d" > /dev/null; echo "BASE $name: $((SECONDS - t)) s from attaching"; sudo shasum "$name/sources.sha256" "$name/disk.img"; sudo rm -rf "$name"
}
raw="-imagekey diskimage-class=CRawDiskImage"
base one-1 BaseSystem.cdr 1 $raw; base four-1 BaseSystem.cdr 4 $raw; base dmg-1 base.dmg 1; base four-2 BaseSystem.cdr 4 $raw; base one-2 BaseSystem.cdr 1 $raw; base dmg-2 base.dmg 1
