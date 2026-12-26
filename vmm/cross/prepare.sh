#!/bin/bash
# Makes what measure.sh needs, on an x86_64 Linux: prepare.sh OUT KERNELS    Env: CCTOOLS, for the kernel of OS X 10.9.5
# KERNELS is vmm/kernel/linux of the branch claude/project-thread-iwph1p.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P) linux=$(cd "$2" && pwd -P)
mkdir -p "$1" && cd "$1"
gcc -O2 -Wall -static -pthread "$here/bench.c" -o bench.amd64
gcc -O2 -Wall -pthread "$here/bench.c" -o bench.amd64.dynamic
aarch64-linux-gnu-gcc -O2 -Wall -static -pthread -mbranch-protection=standard "$here/bench.c" -o bench.arm64
get() { # architecture, mirror, SHA-256
	curl -fsSL --retry 3 -o "$1.deb" "$2/pool/main/l/linux-signed/linux-image-6.8.0-31-generic_6.8.0-31.31_$1.deb"
	echo "$3 $1.deb" | sha256sum -c --quiet
	mkdir -p "$1"
	dpkg-deb -x "$1.deb" "$1"
}
get amd64 http://archive.ubuntu.com/ubuntu fd2ed023c84163e62c73d3b7b613a9b004bd31e335641c23d42bd249e489fbe6
get arm64 http://ports.ubuntu.com 7d0168a6ea0ebc7263fed3cce3dc45153ddd4e0e4a4b2737f74f0bd72cbaa292
cp amd64/boot/vmlinuz* kernel.amd64
gzip -dc arm64/boot/vmlinuz* > kernel.arm64
rm -rf amd64 arm64 ./*.deb
TAG=test-kernel-c66f7c58050d "$linux/publish/fetch.sh" "$PWD/xnu"
"$linux/boot/mkcollection.py" xnu/kernel xnu/open.kc
"$linux/boot/mkboot.py" xnu/open.kc darwin-15.6.elf --args "serial=3 debug=8 rd=md0" --ramdisk xnu/init
if [ -n "${CCTOOLS:-}" ]; then
	"$linux/old/10.9/build.sh" "$PWD/old"
	"$linux/init/build.sh" "$PWD/old/init"
	"$linux/boot/mkboot.py" old/kernel darwin-10.9.elf --args "serial=3 debug=8 rd=md0" --ramdisk old/init
fi
rm -rf xnu old
ls -la
