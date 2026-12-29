#!/bin/bash
# build.sh OUT TAG ...: m1n1 as Asahi Linux publishes it, unchanged, one file per tag. Needs rustup and gcc-aarch64-linux-gnu.
set -euo pipefail
out=$(mkdir -p "$1" && cd "$1" && pwd); shift
work=$(mktemp -d)
for tag in "$@"; do
  git clone -q --depth 1 --branch "$tag" --recurse-submodules --shallow-submodules https://github.com/AsahiLinux/m1n1.git "$work/$tag"
  (cd "$work/$tag" && make -j"$(nproc)" > "$out/$tag.txt" 2>&1 && cp build/m1n1.bin "$out/m1n1-$tag.bin" && cp LICENSE* "$out/" && echo "$tag $(git rev-parse HEAD) $(sha256sum < build/m1n1.bin | cut -c1-64) $(stat -c %s build/m1n1.bin) bytes") || { echo "$tag wasn't built"; tail -5 "$out/$tag.txt" | cut -c1-200; }
done
