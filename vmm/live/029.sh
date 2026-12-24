# Time before the kernel: recovery disk on virtio-blk (boot.efi reads the 66 MB kernel collection from it), OpenCore quiet.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
up() { "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; s=$SECONDS; env BOOT_TIMEOUT=200 "$@" "$GITHUB_WORKSPACE/vmm/ci/vm-up.sh"; echo "== $tag: shell ready $((SECONDS - s)) s after vm-up started"; cp vm/serial.log "log/serial-$tag.log"; }
tag=recblk; up FB=0 RECDEV=virtio-blk
tag=allblk-quietoc; up FB=0 RECDEV=virtio-blk OCDEV=virtio-blk DATADEV=virtio-blk OC_LOG=
tag=ahci-quietoc; up FB=0 OC_LOG=
