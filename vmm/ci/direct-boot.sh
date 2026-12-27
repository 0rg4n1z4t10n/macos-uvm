#!/bin/bash
# Boot a macOS recovery image straight into its kernel with uvm-vmm, no firmware:
#   direct-boot.sh IMAGE VMDIR     start the VM (in the background unless FOREGROUND=1)
#   direct-boot.sh --stop VMDIR    power it off
# IMAGE is an HFS+ disk.img from mkbase.sh (the default base: its boot.kc and boot-uuid lie beside it), Apple's
# BaseSystem.dmg as downloaded, or a raw APFS image (a .cdr from mkrecovery.sh, or mkbase.sh with ROOTFS=apfs).
# VMDIR keeps this VM's files: the raw disk (for a .dmg), the kernel collection and boot UUID taken
# from the image's Preboot volume, the VM's own system-id (made once, so the VM keeps one platform
# UUID and no two VMs share one), serial.log, vsock/ and uvm-vmm.pid.
# Env: CPUS (4), MEM (4G), BOOT_ARGS (serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2: few disk buffers at the start, process 1 raises kern.maxnbuf; two log slots; only serial=0 with one CPU; serial=3 for a console on serial), MORE_BOOT_ARGS (added after BOOT_ARGS or the default), FRESH_MEMORY (1: the loader skips pmap_init's zeroing), TRIM (1: the shorter driver
# list without USB, Bluetooth and Thunderbolt drivers; 0 for USB passthrough), NET=1 (virtio-net through vmnet, as root),
# VSOCK (1), NETKEY (the network entitlement our uvm-net carries, set in the collection),
# UVM_VMM_PAGE_CHUNK (1; empty for the kernel's own way), the product's kernel setup, each one empty to turn it off (docs/boot-decisions.md §42):
# UVM_VMM_KEXTS (kexts.txt beside this script or vmm/kernel/sets/product.txt: only those bundles and what they need), UVM_VMM_LINKEDIT (0: no
# __LINKEDIT, the VMM does the fixups; off adds keepsyms=1), UVM_VMM_LOWMEM (512: page structs for 512 MB at the start; off adds max_valid_dma_addr=512),
# UVM_VMM_SET (an eighth of the page buckets, reads of 256 KB at a page fault), UVM_VMM_FAST_IPI (1), UVM_VMM_READ_NOW (128 KB),
# UVM_VMM_PAGES_LATER (5000 ms) and UVM_VMM_PAGES_PRIORITY (20: the rest of the page structs by a thread of that priority),
# UVM_VMM_CLOCK_LATER, UVM_VMM_KEEP_KLD, UVM_VMM_FRESH_PANIC, UVM_VMM_WHOLE_NEST (1 each: §42), UVM_VMM_READY (off; 1: the kernel as prepared by the first start, kept beside the collection for the next, one file for each set of settings, §44),
# UVM_VMM_NOT_LOADED (com.apple.nke.applicationfirewall: security extensions that the kernel leaves alone; up to macOS 14 this one drops every UDP
# packet that comes in while Apple's firewall service isn't running; empty, or UVM_VMM_SECURE=1, loads it),
# DISKS (more raw images after the base, such as layers and a data disk, separated by commas or spaces, PATH:ro read-only),
# WRITES (the file that keeps the guest's changes to the base, uvm-vmm's writes=; VMDIR/disk.writes, relative to VMDIR),
# SHARES (folders of the host, one to a line, TAG=PATH or TAG=PATH:ro; mount_virtiofs TAG FOLDER in the guest, as in vmm/hv/README.md),
# PORTS ([IP:]HOSTPORT:GUESTPORT, separated by commas or spaces, as in vmm/hv/README.md), DISKDEV (virtio-blk, or ahci-hd), MSIX (1: virtio devices offer MSI-X; else MSI and a pin), PAUSE_EXIT=1 (an exit at each PAUSE, which the VMM only counts: 7,000 in a boot, 084), VMM_CORE (uvm-vmm-core), FOREGROUND=1 (stay attached; serial on stdout),
# A base of macOS 10.x (image.json beside it says so; base-spec.sh made it, boot.kc is from tools/unpack-kernel.py) starts otherwise: on a copy of
# its own, VMDIR/disk.img, new at each start, as the guest writes to it; disks at ahci-hd; NETDEV (e1000; virtio-net from 10.15 on); no vsock but
# LINE=1, a disk that carries the agent's stream (guest/agent_line.c; uvmctl.py --vsock VMDIR finds it); of the changes to the kernel only
# FRESH_MEMORY; and up to 10.12 UVM_VMM_CPU_MODEL=306a9, a processor that these kernels know. What is set in the environment stays.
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

extradev=virtio-blk
older=$(cat "$(dirname "$image")/image.json" image.json 2> /dev/null | sed -n 's/.*"macOS": "\([0-9.]*\)".*/\1/p' | head -1 || true)
case $older in 10.*) ;; *) older= ;; esac
[ "$older" != 10.16 ] || older=
{ [ -z "$older" ] && grep -qs '"cache_hashes": "later"' "$(dirname "$image")/image.json" image.json; } && later=1 || later=0
export UVM_VMM_CACHE_LATER=${UVM_VMM_CACHE_LATER-$later}
if [ -n "$older" ]; then
  NETKEY='' VSOCK=${VSOCK-0} LINE=${LINE-1} DISKDEV=${DISKDEV:-ahci-hd} NETDEV=${NETDEV:-e1000} TRIM=${TRIM:-0}
  extradev=$DISKDEV
  for v in KEXTS LINKEDIT LOWMEM SET FAST_IPI CLOCK_LATER KEEP_KLD FRESH_PANIC WHOLE_NEST READ_NOW PAGES_LATER PAGES_PRIORITY PAGE_CHUNK; do
    v=UVM_VMM_$v; [ -n "${!v+set}" ] || printf -v "$v" ''; done
  export UVM_VMM_CACHE_LATER=${UVM_VMM_CACHE_LATER-0}
  BOOT_ARGS=${BOOT_ARGS:-serial=0 keepsyms=1}
  case $older in 10.[0-9]|10.[0-9].*|10.1[0-2]|10.1[0-2].*) export UVM_VMM_CPU_MODEL=${UVM_VMM_CPU_MODEL-306a9} ;; esac
  [ -n "${UVM_VMM_CPU_MODEL:-}" ] || unset UVM_VMM_CPU_MODEL
fi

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

if [ -n "$older" ] && [ "$disk" != "$PWD/disk.img" ]; then
  rm -f disk.img; cp -c "$disk" disk.img 2> /dev/null || cp "$disk" disk.img
  chmod u+w disk.img; disk=$PWD/disk.img
fi

[ -s system-id ] || od -An -N16 -tx1 /dev/urandom | tr -d ' \n' > system-id
kexts=$here/kexts.txt; [ -f "$kexts" ] || kexts=$here/../kernel/sets/product.txt
export UVM_VMM_KEXTS=${UVM_VMM_KEXTS-$kexts} UVM_VMM_LINKEDIT=${UVM_VMM_LINKEDIT-0} UVM_VMM_LOWMEM=${UVM_VMM_LOWMEM-512}
export UVM_VMM_SET=${UVM_VMM_SET-vm_page_bucket_count=131072,preheat_min_bytes=32768:262144} UVM_VMM_FAST_IPI=${UVM_VMM_FAST_IPI-1}
export UVM_VMM_CLOCK_LATER=${UVM_VMM_CLOCK_LATER-1} UVM_VMM_KEEP_KLD=${UVM_VMM_KEEP_KLD-1} UVM_VMM_FRESH_PANIC=${UVM_VMM_FRESH_PANIC-1} UVM_VMM_WHOLE_NEST=${UVM_VMM_WHOLE_NEST-1}
export UVM_VMM_READY=${UVM_VMM_READY-} UVM_VMM_READ_NOW=${UVM_VMM_READ_NOW-128} UVM_VMM_PAGES_LATER=${UVM_VMM_PAGES_LATER-5000} UVM_VMM_PAGES_PRIORITY=${UVM_VMM_PAGES_PRIORITY-20}
for v in UVM_VMM_CLOCK_LATER UVM_VMM_KEEP_KLD UVM_VMM_FRESH_PANIC UVM_VMM_WHOLE_NEST UVM_VMM_READY UVM_VMM_KEXTS UVM_VMM_LINKEDIT UVM_VMM_LOWMEM UVM_VMM_SET UVM_VMM_FAST_IPI UVM_VMM_READ_NOW UVM_VMM_PAGES_LATER UVM_VMM_PAGES_PRIORITY; do
  [ -n "${!v}" ] || unset "$v"; done
fast="serial=0 delay_above_gb=1 nbuf=1024 lq_nslots=2"; [ -n "${UVM_VMM_LOWMEM:-}" ] || fast+=" max_valid_dma_addr=512"
[ -n "${UVM_VMM_LINKEDIT:-}" ] || fast+=" keepsyms=1"
[ "${CPUS:-4}" -le 1 ] && fast="serial=0"
bootargs=${BOOT_ARGS:-$fast}${MORE_BOOT_ARGS:+ $MORE_BOOT_ARGS}
[ ! -s "${WRITES:-disk.writes}" ] || bootargs+=" uvm.check=1"
export UVM_VMM_SYSTEM_ID UVM_VMM_SMC=1 UVM_VMM_FRESH_MEMORY=${FRESH_MEMORY:-1} UVM_VMM_TRIM=${TRIM:-1}
export UVM_VMM_PAGE_CHUNK=${UVM_VMM_PAGE_CHUNK-1}
export UVM_VMM_DROP_CLASSES=${UVM_VMM_DROP_CLASSES-IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*}
[ "${UVM_VMM_SECURE:-}" = 1 ] || export UVM_VMM_NOT_LOADED=${UVM_VMM_NOT_LOADED-com.apple.nke.applicationfirewall}
UVM_VMM_SYSTEM_ID=$(cat system-id)

onevm
asroot=(); [ -n "${NET:-}" ] && asroot=(sudo --preserve-env="$(env | sed -n 's/^\(UVM_[A-Z0-9_]*\)=.*/\1/p' | paste -sd, -)")
mkdir -p vsock; rm -f vsock/line
if [ "${LINE:-}" = 1 ]; then python3 "$here/uvmctl.py" line vsock/line; bootargs+=" uvm.line=disk"; fi
msi=-W; [ "${MSIX:-}" != 1 ] || msi=
writes=${WRITES:-disk.writes}; case $writes in *,*) echo "direct-boot.sh: WRITES=$writes: a path without commas" >&2; exit 2 ;; esac
args=(-A -H ${PAUSE_EXIT:+-P} -u -w $msi -c "${CPUS:-4}" -m "${MEM:-4G}" -s 0:0,hostbridge -s 3,"${DISKDEV:-virtio-blk}","$disk",writes="$writes")
[ -n "${NET:-}" ] && args+=(-s "6,${NETDEV:-virtio-net}")
[ "${LINE:-}" = 1 ] && args+=(-s 5,ahci-hd,"$PWD/vsock/line")
[ -n "${FB:-}" ] && mkdir -p fb && args+=(-s 4,fbuf,w=1280,h=800,dump="$PWD/fb")
[ "${VSOCK-1}" = 1 ] && args+=(-s 7,virtio-sock,guest_cid=3,path="$PWD/vsock")
disks=${DISKS:-}; slot=8; for d in ${disks//,/ }; do ro=; case $d in *:ro) d=${d%:ro} ro=,ro ;; esac
  args+=(-s "$slot,$extradev,$(cd "$here_was" && cd "$(dirname "$d")" && pwd)/$(basename "$d")$ro"); slot=$((slot + 1)); done
slot=24; while IFS= read -r d; do [ -n "$d" ] || continue; ro=; case $d in *:ro) d=${d%:ro} ro=ro, ;; esac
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
