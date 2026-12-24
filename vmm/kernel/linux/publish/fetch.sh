#!/bin/bash
# Gets published test kernels, so that nothing has to be built: fetch.sh WORKDIR [NAME...]    Env: TAG (default: what key.sh prints)
# WORKDIR/kernel becomes the plain one, WORKDIR/NAME/kernel the others, WORKDIR/init process 1. Fails if that tag isn't published.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P)
tag=${TAG:-$("$here/key.sh")} url=https://github.com/0rg4n1z4t10n/macos-uvm/releases/download
mkdir -p "$1" && cd "$1"
shift
curl -fsSL --retry 3 -o SHA256SUMS "$url/$tag/SHA256SUMS"
get() {
	curl -fsSL --retry 3 -o "$1" "$url/$tag/$1"
	grep " $1\$" SHA256SUMS | sha256sum -c --quiet
}
for name in plain "$@"; do
	get "uvm-test-kernel-$name.tar.zst"
	tar --zstd -xf "uvm-test-kernel-$name.tar.zst"
	rm "uvm-test-kernel-$name.tar.zst"
done
mv plain/* .
rmdir plain
get init
chmod +x init
