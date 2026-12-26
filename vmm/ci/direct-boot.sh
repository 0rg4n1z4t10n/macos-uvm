#!/bin/bash
# Boot a macOS recovery image straight into its kernel with uvm-vmm, no firmware:
#   direct-boot.sh IMAGE VMDIR     start the VM (in the background unless FOREGROUND=1)
#   direct-boot.sh --stop VMDIR    power it off
# IMAGE is an HFS+ disk.img from mkbase.sh (the default base: its boot.kc and boot-uuid lie beside it), Apple's
# BaseSystem.dmg as downloaded, or a raw APFS image (a .cdr from mkrecovery.sh, or mkbase.sh with ROOTFS=apfs).
# VMDIR keeps this VM's files: the raw disk (for a .dmg), the kernel collection and boot UUID taken
# from the image's Preboot volume, the VM's own system-id (made once, so the VM keeps one platform
# UUID and no two VMs share one), serial.log, vsock/ and uvm-vmm.pid.
# Env: CPUS (4), MEM (4G), MORE_BOOT_ARGS (added after BOOT_ARGS or the default), NET=1 (vmnet, as root), VSOCK (1), NETKEY (the network entitlement
# our uvm-net carries, set in the collection where the version asks for one), UVM_VMM_READY (off; 1: the kernel as prepared by the first start, kept
# beside the collection for the next, one file for each set of settings, §45),
# every setting of toggles/toggles.tsv with WHEN "start": what the base's version of macOS (image.json beside IMAGE or in VMDIR) starts with, from the
# processor model and the kind of disk to each change to the kernel (docs/version-toggles.md). One that is set in the environment stays, and an empty one
# turns the change off, such as UVM_VMM_KEXTS= for all drivers. BOOT_ARGS=serial=3 is for a console on serial. FRESH_MEMORY and TRIM are short for
# UVM_VMM_FRESH_MEMORY and UVM_VMM_TRIM (TRIM=0 for USB passthrough). UVM_VMM_KEXTS=kexts.txt is that file beside this script or
# vmm/kernel/sets/product.txt. Without UVM_VMM_LINKEDIT=0 the arguments get keepsyms=1, without UVM_VMM_LOWMEM max_valid_dma_addr=512,
# DISKS (more raw images after the base, such as layers and a data disk, separated by commas or spaces, PATH:ro read-only),
# SHARES (folders of the host, one to a line, TAG=PATH or TAG=PATH:ro; mount_virtiofs TAG FOLDER in the guest, as in vmm/hv/README.md),
# PORTS ([IP:]HOSTPORT:GUESTPORT, separated by commas or spaces, as in vmm/hv/README.md), MSIX (1: virtio devices offer MSI-X; else MSI and a pin), PAUSE_EXIT=1 (an exit at each PAUSE, which the VMM only counts: 7,000 in a boot, 084), VMM_CORE (uvm-vmm-core), FOREGROUND=1 (stay attached; serial on stdout),
# With OWN_DISK in the list (macOS 10.x) the VM starts on a copy of the base, VMDIR/disk.img, new at each start, as the guest writes to it; with LINE it
# has no vsock but a disk that carries the agent's stream (guest/agent_line.c; uvmctl.py --vsock VMDIR finds it).
# UVM_VMM_SECURE=1 (the stock kernel's security checks, NETKEY kept as a named exception: docs/boot-decisions.md, "Security checks"; on a base made
# with mkbase.sh's SECURE=1 it adds uvm.launchd=1, so Apple's launchd runs amfid and the other services that the checks need).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ $# -eq 2 ] || { sed -n '2,/^set /s/^# \{0,1\}//p' "$0" | grep -v '^set '; exit 2; }
. "$here/stopvmm.sh"
VMM_CORE=${VMM_CORE:-$here/../hv/build/uvm-vmm-core}
if [ "$1" = --stop ]; then
  cd "$2"; sudo -n pkill -QUIT -f "$VMM_CORE" 2>/dev/null; rm -f vsock/line; stopvmm "$VMM_CORE" "$(cat uvm-vmm.pid 2>/dev/null)"; exit
fi
image=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
here_was=$PWD; mkdir -p "$2"; cd "$2"
secure_base=; { [ -f "$(dirname "$image")/secure-base" ] || [ -f secure-base ]; } && secure_base=1
[ "${UVM_VMM_SECURE:-}" = 1 ] && [ -n "$secure_base" ] && MORE_BOOT_ARGS="${MORE_BOOT_ARGS:+$MORE_BOOT_ARGS }uvm.launchd=1"
[ "${UVM_VMM_SECURE:-}" = 1 ] && [ -z "$secure_base" ] && echo "UVM_VMM_SECURE=1 on a base made without mkbase.sh's SECURE=1: its library cache keeps hashes for its code only and libnetwork stays changed (S7, S9)" >&2

about=$(cat "$(dirname "$image")/image.json" 2> /dev/null || cat image.json 2> /dev/null || true)
version=$(sed -n 's/.*"macOS": "\([0-9.]*\)".*/\1/p' <<< "$about" | head -1); case $version in 10.16*) version=11.0.1 ;; esac

# What this version of macOS starts with (docs/version-toggles.md). What is set in the environment stays.
[ -z "${FRESH_MEMORY:-}" ] || export UVM_VMM_FRESH_MEMORY=$FRESH_MEMORY
[ -z "${TRIM:-}" ] || export UVM_VMM_TRIM=$TRIM
[ "${UVM_VMM_SECURE:-}" != 1 ] || export UVM_VMM_NOT_LOADED=${UVM_VMM_NOT_LOADED-}
callers_args=${BOOT_ARGS+set} callers_key=${NETKEY:-}; unset NETKEY
toggles=$here/toggles.tsv; [ -f "$toggles" ] || toggles=$here/../toggles/toggles.tsv
reader=$here/toggles.awk; [ -f "$reader" ] || reader=$here/../toggles/toggles.awk
settings=$(awk -v version="$version" -v when=start -f "$reader" "$toggles")
while IFS= read -r setting; do
  name=${setting%%=*}; [ -n "${!name+set}" ] || export "$name=${setting#*=}"
done <<< "$settings"
[ -n "$NETKEY" ] && NETKEY=$callers_key
if [ "$LINE" = 1 ]; then
  extradev=$DISKDEV VSOCK=${VSOCK-0} later=0
else
  extradev=virtio-blk later=0; ! grep -qs '"cache_hashes": "later"' <<< "$about" || later=1
fi
export UVM_VMM_CACHE_LATER=${UVM_VMM_CACHE_LATER-$later}

disk=$image
if [ "${image##*.}" = dmg ]; then
  disk=$PWD/disk.cdr
  if [ ! -f "$disk" ] || [ "$image" -nt "$disk" ]; then
    rm -f "$disk"; hdiutil convert -quiet "$image" -format UDTO -o "$PWD/disk"
  fi
fi

# An HFS+ base from mkbase.sh or hostbase.sh brings its kernel collection and media=UUID along.
src=$(dirname "$image")
if grep -qs '^media=' "$src/boot-uuid" && [ -f "$src/boot.kc" ] && [ "$src" != "$PWD" ]; then
  cp "$src/boot-uuid" boot-uuid
  kc=$src/boot.kc
  if [ -n "${NETKEY:-}" ]; then
    # Patched once for each key, beside the base: patching a 66 MB collection takes seconds.
    kc=$src/boot-net.kc
    if [ ! -f "$kc" ] || [ "$src/boot.kc" -nt "$kc" ] || [ "$(cat "$src/boot-net.key" 2> /dev/null)" != "$NETKEY" ]; then
      cp "$src/boot.kc" "$kc.new" && chmod u+w "$kc.new"
      python3 "$here/../guest/netkey.py" "$kc.new" "$NETKEY" > /dev/null || { rm -f "$kc.new"; echo "netkey.py can't change this kernel collection, so no VM starts with NETKEY" >&2; exit 2; }
      mv "$kc.new" "$kc" && printf %s "$NETKEY" > "$src/boot-net.key"
    fi
  fi
  [ "$(readlink boot.kc 2> /dev/null)" = "$kc" ] || ln -sf "$kc" boot.kc
fi
# hostbase/hostbase.sh puts boot.kc and boot-uuid (media=UUID) here itself.
if ! grep -qs '^media=' boot-uuid && { [ ! -f boot.kc ] || [ "$disk" -nt boot.kc ]; }; then
  dev=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$disk" | awk 'NR==1 {print $1}')
  trap 'hdiutil detach "$dev" > /dev/null 2>&1 || true' EXIT
  pre=$(python3 "$here/../recovery/volumes.py" "$dev" | awk -F'\t' '$2 == "Preboot" {print $1}')
  mnt=$(mktemp -d)
  sudo mount -t apfs -o rdonly,nobrowse "/dev/$pre" "$mnt"
  kc=$(sudo find "$mnt" -path "*/boot/System/Library/KernelCollections/BootKernelExtensions.kc" | head -1)
  [ -n "$kc" ] || { sudo umount "$mnt"; echo "no kernel collection in $image" >&2; exit 1; }
  sudo cp "$kc" boot.kc && sudo chown "$(id -u)" boot.kc
  echo "${kc#"$mnt"/}" | cut -d/ -f1 > boot-uuid
  sudo umount "$mnt"; rmdir "$mnt"
  hdiutil detach "$dev" > /dev/null; trap - EXIT
  [ -n "${NETKEY:-}" ] && python3 "$here/../guest/netkey.py" boot.kc "$NETKEY" > /dev/null
fi

if [ "$OWN_DISK" = 1 ] && [ "$disk" != "$PWD/disk.img" ]; then
  rm -f disk.img; cp -c "$disk" disk.img 2> /dev/null || cp "$disk" disk.img
  chmod u+w disk.img; disk=$PWD/disk.img
fi

[ -s system-id ] || od -An -N16 -tx1 /dev/urandom | tr -d ' \n' > system-id
if [ "$UVM_VMM_KEXTS" = kexts.txt ]; then
  UVM_VMM_KEXTS=$here/kexts.txt; [ -f "$UVM_VMM_KEXTS" ] || UVM_VMM_KEXTS=$here/../kernel/sets/product.txt
fi
export UVM_VMM_READY=${UVM_VMM_READY-}
for v in CPU_MODEL CLOCK_LATER KEEP_KLD FRESH_PANIC WHOLE_NEST READY KEXTS LINKEDIT LOWMEM SET FAST_IPI READ_NOW PAGES_LATER PAGES_PRIORITY NOT_LOADED; do
  v=UVM_VMM_$v; [ -n "${!v:-}" ] || unset "$v"; done
if [ -z "$callers_args" ]; then
  case $BOOT_ARGS in *delay_above_gb*) [ -n "${UVM_VMM_LOWMEM:-}" ] || BOOT_ARGS+=" max_valid_dma_addr=512" ;; esac
  case $BOOT_ARGS in *keepsyms*) ;; *) [ -n "${UVM_VMM_LINKEDIT:-}" ] || BOOT_ARGS+=" keepsyms=1" ;; esac
  BOOT_ARGS=${BOOT_ARGS# }
  [ "${CPUS:-4}" -gt 1 ] || BOOT_ARGS="serial=0"
fi
bootargs=$BOOT_ARGS${MORE_BOOT_ARGS:+ $MORE_BOOT_ARGS}
[ ! -s disk.writes ] || bootargs+=" uvm.check=1"
export UVM_VMM_SYSTEM_ID UVM_VMM_SMC=1
UVM_VMM_SYSTEM_ID=$(cat system-id)

onevm
asroot=(); [ -n "${NET:-}" ] && asroot=(sudo --preserve-env="$(env | sed -n 's/^\(UVM_[A-Z0-9_]*\)=.*/\1/p' | paste -sd, -)")
mkdir -p vsock; rm -f vsock/line
if [ "${LINE:-}" = 1 ]; then python3 "$here/uvmctl.py" line vsock/line; bootargs+=" uvm.line=disk"; fi
msi=-W; [ "${MSIX:-}" != 1 ] || msi=
args=(-A -H ${PAUSE_EXIT:+-P} -u -w $msi -c "${CPUS:-4}" -m "${MEM:-4G}" -s 0:0,hostbridge -s 3,"$DISKDEV","$disk",writes=disk.writes)
[ -n "${NET:-}" ] && args+=(-s "6,$NETDEV")
[ "${LINE:-}" = 1 ] && args+=(-s 5,ahci-hd,"$PWD/vsock/line")
[ -n "${FB:-}" ] && mkdir -p fb && args+=(-s 4,fbuf,w=1280,h=800,dump="$PWD/fb")
[ "${VSOCK-1}" = 1 ] && args+=(-s 7,virtio-sock,guest_cid=3,path="$PWD/vsock")
disks=${DISKS:-}; slot=8; for d in ${disks//,/ }; do ro=; case $d in *:ro) d=${d%:ro} ro=,ro ;; esac
  args+=(-s "$slot,$extradev,$(cd "$here_was" && cd "$(dirname "$d")" && pwd)/$(basename "$d")$ro"); slot=$((slot + 1)); done
slot=24; while IFS= read -r d; do [ -n "$d" ] || continue; ro=; case $d in *:ro) d=${d%:ro} ro=ro, ;; esac
  [ "$FOLDERS" = 1 ] || { echo "macOS $version has no driver for shared folders" >&2; exit 2; }
  args+=(-s "$slot,virtio-fs,${ro}tag=${d%%=*},path=$(cd "$here_was" && cd "${d#*=}" && pwd)"); slot=$((slot + 1)); done <<< "${SHARES:-}"
ports=${PORTS:-}; for d in ${ports//,/ }; do args+=(-p "$d"); done
args+=(-s 31,lpc -l com1,stdio -f "kcboot,$PWD/boot.kc,$(cat boot-uuid),$bootargs")
if [ -n "${FOREGROUND:-}" ]; then
  exec ${asroot[@]+"${asroot[@]}"} "$VMM_CORE" "${args[@]}"
fi
rm -f serial.log
nohup ${asroot[@]+"${asroot[@]}"} "$VMM_CORE" "${args[@]}" < /dev/null > serial.log 2> vmm.err &
echo $! > uvm-vmm.pid
echo "uvm-vmm $(cat uvm-vmm.pid): $(basename "$image"), system-id $(cat system-id), serial in $PWD/serial.log"
