#!/bin/bash
# The tests of what the VMM does with the host's files and sockets, on macOS: mac.sh [fs] [publish] [vsock]
# On Linux, ZIG=PATH compiles them for macOS and runs nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
out=${OUT:-$(mktemp -d)}
[ $# -gt 0 ] || set -- fs publish vsock
cc=(cc -arch x86_64)
[ -z "${ZIG:-}" ] || cc=("$ZIG" cc -target x86_64-macos.13.0 -Ilinux-check/include -Flinux-check/frameworks)
build() { # OUTPUT SOURCE...
  local bin=$1; shift
  "${cc[@]}" -std=gnu11 -O2 -g -w -DXHYVE_CONFIG_ASSERT -DBOOT_WAIT=3000 -DANSWER_WAIT=1500 $inc -Isrc/include -o "$bin" "$@" -framework CoreFoundation
}
status=0
for t in "$@"; do
  inc=
  case $t in
    fs) sources="src/lib/virtio.c src/lib/fuse_server.c src/lib/pci_virtio_fs.c src/lib/share_watch.c tests/testvm.c tests/test_fs.c" ;;
    publish) sources="src/lib/publish.c tests/test_publish.c" ;;
    vsock) sources="src/lib/virtio.c src/lib/pci_virtio_sock.c tests/testvm.c tests/guest_vsock.c tests/test_vsock.c"; inc=-Itests ;;
    *) echo "no test $t" >&2; exit 2 ;;
  esac
  # shellcheck disable=SC2086
  build "$out/$t" $sources
  [ -z "${ZIG:-}" ] || continue
  echo "== $t"
  "$out/$t" || { echo "$t failed: status $?"; status=1; }
done
exit $status
