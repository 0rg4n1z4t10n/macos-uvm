#!/bin/sh
# Tests the virtio-sock and virtio-console devices on Linux, without a VM:
# the device sources run against a made-up guest (testvm.c, guest_vsock.c),
# plain and under the address, undefined behaviour and thread sanitizers.
# Usage: tests/run.sh [plain|asan|tsan]...   (all three by default)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
hv=$(dirname "$here")
out=${OUT:-$(mktemp -d)}
CC=${CC:-gcc}
[ $# -gt 0 ] || set -- plain asan tsan

for v in "$@"; do
  case $v in
    plain) san="-O2"; scale=1 ;;
    asan) san="-O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined"; scale=4 ;;
    # The fences order guest and device; tsan only sees the acquire/release pairs.
    tsan) san="-O1 -fsanitize=thread -Wno-tsan"; scale=8 ;;
    *) echo "unknown variant $v" >&2; exit 2 ;;
  esac
  for t in vsock console; do
    case $t in vsock) src="guest_vsock.c test_vsock.c"; dev=sock ;; *) src=test_console.c; dev=console ;; esac
    ( cd "$here" && $CC -std=gnu11 -D_GNU_SOURCE -g -fno-common -fno-omit-frame-pointer $san \
        -Wall -Wextra -Wno-unused-parameter -Wno-sign-compare \
        -I"$here/shim" -isystem "$hv/src/include" testvm.c $src \
        "$hv/src/lib/virtio.c" "$hv/src/lib/pci_virtio_$dev.c" -o "$out/$t-$v" -lpthread )
    echo "== $t, $v"
    # The console test makes the device's set-up fail, which leaves things
    # behind because the VMM exits then.
    case $t in console) export ASAN_OPTIONS=detect_leaks=0 ;; *) unset ASAN_OPTIONS ;; esac
    TEST_SCALE=$scale "$out/$t-$v"
  done
done
