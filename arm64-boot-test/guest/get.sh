#!/bin/bash
# The guest's first process, its agent and hostfs, which writes the disk, are built from vmm/ at the commit in guest/commit. What keeps a VM's writes comes from a later one.
set -euo pipefail
cd "$(dirname "$0")/.."
c=$(cat guest/commit); rm -rf build/guest; mkdir -p build/guest
git cat-file -e "$c^{commit}" 2> /dev/null || git fetch -q --depth 1 origin "$c"
git -C "$(git rev-parse --show-toplevel)" archive "$c" vmm/guest vmm/hostbase | tar x -C build/guest
patch -s -d build/guest -p1 < guest/hostfs-owner.patch
patch -s -d build/guest -p1 < guest/launchd-at-once.patch
patch -s -d build/guest -p1 < guest/hostfs-restricted.patch
patch -s -d build/guest -p1 < guest/hostfs-readable.patch
patch -s -d build/guest -p1 < guest/layer-mount.patch
patch -s -d build/guest -p1 < guest/launchd-no-wait.patch
patch -s -d build/guest -p1 < guest/io-name.patch
patch -s -d build/guest -p1 < guest/console-no-wait.patch
patch -s -d build/guest -p1 < guest/protected-root.patch
patch -s -d build/guest -p1 < guest/preboot-volume.patch
patch -s -d build/guest -p1 < guest/hostfs-room.patch
patch -s -d build/guest -p1 < guest/writable.patch
patch -s -d build/guest -p1 < guest/stop-writes.patch
patch -s -d build/guest -p1 < guest/dns-listener.patch
patch -s -d build/guest -p1 < guest/private-folder.patch
patch -s -d build/guest -p1 < guest/clock.patch
patch -s -d build/guest -p1 < guest/real-folders.patch
patch -s -d build/guest -p1 < guest/other-system.patch
w=8c637e6265c485e481db16805c5cabb4ec9927b2
git cat-file -e "$w^{commit}" 2> /dev/null || git fetch -q --depth 1 origin "$w"
git -C "$(git rev-parse --show-toplevel)" archive "$w" vmm/guest/writable.c vmm/hv/src/lib/block_cow.c vmm/hv/src/include/xhyve/block_cow.h | tar x -C build/guest
