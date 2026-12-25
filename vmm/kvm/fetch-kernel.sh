#!/bin/bash
# Prints the folder that holds an unpacked Ubuntu kernel (boot/vmlinuz-*,
# lib/modules/*), downloading it with apt on first use.
set -euo pipefail

cache=${UVM_KVM_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/uvm-kvm}
version=${UVM_KVM_KERNEL:-}

if [ -z "$version" ] && [ -f "$cache/kernel" ]; then
	version=$(cat "$cache/kernel")
fi
if [ -z "$version" ]; then
	version=$(apt-cache depends linux-image-virtual |
		sed -n 's/.*Depends: linux-image-\([0-9].*\)/\1/p' | head -1)
fi
[ -n "$version" ] || { echo "no linux-image-virtual in apt's lists; run apt-get update" >&2; exit 1; }

dir=$cache/$version
if [ ! -f "$dir/.done" ]; then
	rm -rf "$dir"
	mkdir -p "$dir/deb" "$dir/root"
	packages=("linux-image-$version" "linux-modules-$version")
	# Newer releases have no separate package for the rarer modules.
	if [ -n "$(apt-cache madison "linux-modules-extra-$version")" ]; then
		packages+=("linux-modules-extra-$version")
	fi
	(cd "$dir/deb" && apt-get download "${packages[@]}" >&2)
	for deb in "$dir"/deb/*.deb; do
		dpkg-deb -x "$deb" "$dir/root"
	done
	rm -rf "$dir/deb"
	[ -d "$dir/root/lib" ] || ln -s usr/lib "$dir/root/lib"
	depmod -b "$dir/root" "$version"
	touch "$dir/.done"
fi
mkdir -p "$cache"
echo "$version" > "$cache/kernel"
echo "$dir/root"
