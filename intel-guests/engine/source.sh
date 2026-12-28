# The engine: Hybrid Hypervisor (MIT, Sam Henri Gold), as it is, at one commit. source.sh is read by the build scripts.
engine_source() { # FOLDER: puts it there and says where the engine is in it
	local url=https://github.com/nfzerox/virtualintelmaconapplesilicon commit=08136f6fe7d3d8c0398f8b13db7c0b5f13bfa4e9
	if [ "$(git -C "$1" rev-parse HEAD 2> /dev/null)" != $commit ]; then
		git init -q "$1" && git -C "$1" fetch -q --depth 1 "$url" $commit && git -C "$1" checkout -q FETCH_HEAD
	fi
	git -C "$1" checkout -q -f HEAD
	echo "$1/Source/HybridHypervisor"
}
