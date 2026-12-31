# The engine: Hybrid Hypervisor (MIT, Sam Henri Gold) at one commit, with our translations kept between starts (kept.h), shared between processes (shared.h) and moved to other addresses (models.h).
# source.sh is read by the build scripts.
engine_source() { # FOLDER: puts it there and says where the engine is in it
	local url=https://github.com/nfzerox/virtualintelmaconapplesilicon commit=08136f6fe7d3d8c0398f8b13db7c0b5f13bfa4e9
	if [ "$(git -C "$1" rev-parse HEAD 2> /dev/null)" != $commit ]; then
		git init -q "$1" && git -C "$1" fetch -q --depth 1 "$url" $commit && git -C "$1" checkout -q FETCH_HEAD
	fi
	git -C "$1" checkout -q -f HEAD
	local hh=$1/Source/HybridHypervisor ours; ours=$(dirname "${BASH_SOURCE[0]}")
	patch -s -d "$hh" -p1 < "$ours/patches/kept.patch"
	patch -s -d "$hh" -p1 < "$ours/patches/report.patch"
	patch -s -d "$hh" -p1 < "$ours/patches/posted.patch"
	{ echo "#define TR_BUILD \"$commit $(cat "$ours/kept.h" "$ours/shared.h" "$ours/models.h" "$ours/where.h" "$ours/ways.h" "$ours/tags.h" "$ours/anywhere.h" "$ours/marks.h" "$ours/patches/kept.patch" | cksum)\""; cat "$ours/kept.h"; } > "$hh/Sources/CEngine/kept.h"
	cp "$ours/shared.h" "$ours/models.h" "$ours/where.h" "$ours/ways.h" "$ours/tags.h" "$ours/anywhere.h" "$ours/marks.h" "$hh/Sources/CEngine/"
	echo "$hh"
}
