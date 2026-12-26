#!/bin/bash
# base-check.sh VERSION WORK [full|small]: on Linux, a base disk from all of a macOS: whole-macos.py, then the VMM's own base-spec.sh and hostfs (compat/uvm-ref with
# our patches), and the disk's files compared with what was unpacked. Our guest programs are stand-ins, as nothing starts here. Needs sudo, hfsprogs.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) v=$1 what=${3:-full}; mkdir -p "$2"; w=$(cd "$2" && pwd)
top=$here/../..; ref=$(cat "$here/../uvm-ref")
git -C "$top" fetch -q --no-tags --depth 1 origin "$ref"; git -C "$top" worktree add -q --detach "$w/uvm" FETCH_HEAD
(cd "$w/uvm" && git apply "$here"/../uvm-patches/*.patch "$here"/../toggles/patch/*.patch "$here"/patch/*.patch)
make -s -C "$w/uvm/vmm/hostbase" CC=cc
mkdir -p "$w/guest"; for f in uvm-pid1 uvm-init uvm-net uvm-ifname.dylib lookup; do echo "$f" > "$w/guest/$f"; done
python3 "$here/whole-macos.py" "$v" "$w/root" $([ "$what" = small ] && echo --small)
df -h "$w" | tail -1
kernel=$w/root/System/Library/KernelCollections/BootKernelExtensions.kc
PATH="$here:$PATH" ROOT="$w/root" FACTS="$w/root.facts" GUEST="$w/guest" KERNEL="$kernel" "$w/uvm/vmm/hostbase/hostbase.sh" image "$w/base" "$what"
rm "$w/base/boot.kc"
sudo modprobe hfsplus 2> /dev/null || sudo apt-get install -y -qq "linux-modules-extra-$(uname -r)" > /dev/null
sudo python3 "$here/disk-check.py" "$w/base/disk.img" "$w/root.json" "$w/mnt"
