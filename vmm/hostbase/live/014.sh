# 013 again, which had walked into the Data volume. # Live mode after 010 (6.8 s against recovery's 3.8): the map read by several threads, where the time goes, a list of what to read ahead, the
# cache's signature in two parts, fewer files; an image of the host's files; and what identifies the system, for the same on a second Mac (016). Nine starts at most, on macos-15-intel.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; [ -f rec/disk.img ] || "$B/mkbase.sh" rec > mkbase.log 2>&1; rm -rf hostfs "$HOME/Library/Caches/macos-uvm/host"
grep "made in" mkbase.log | cut -c1-120
export NET=1 NETKEY=$KEY LIMIT=60 UVM_VMM_WATCH=pmap_initialized,gIOCatalogue,real_ncpus,kernproc,rootdev,rootvp,rootvnode
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
once() { boot "$1" "${1%%-*}"; steps "$1"; [ -s "vm-$1/ready.json" ] || { tail -c 2000 "vm-$1/vmm.err"; tail -c 2000 "vm-$1/start.log"; }; down "$1"; }

"$H/base-spec.sh" full > full.spec; "$H/base-spec.sh" small > small.spec
for n in 8 32 1; do sudo purge; ( time CACHE_HASHES=code HOSTFS_WALKERS=$n "$H/build/hostfs" map full.spec full.map ) 2>&1 | grep "volume\|real" | sed "s/^/MAP $n /"; done
( time CACHE_HASHES=code "$H/build/hostfs" map small.spec small.map ) 2>&1 | grep "volume\|real" | sed "s/^/MAP small /"
rm -f *.map
base=$("$H/hostbase.sh" map); cat "$base/image.json"; "$H/hostbase.sh" recipe
once live-1; once rec-1
"$B/warmlist.sh" "$base" "$PWD/log/warm-host.txt"; wc log/warm-host.txt; export WARM=$PWD/log/warm-host.txt
"$H/hostbase.sh" map; once live-2
export CACHE_HASHES=later; "$H/hostbase.sh" map; once live-later-1; once rec-2; once live-later-2; unset CACHE_HASHES
FILES=small once live-small
unset UVM_VMM_WATCH

base=$("$H/hostbase.sh" map)
( time perl -e 'alarm shift; exec @ARGV' 420 "$H/build/hostfs" sums "$base/disk.map" full.sums ) 2>&1 | grep real
[ -f full.sums ] && { wc -l full.sums; grep -v "/vmm/\|/out/" full.sums | shasum -a 256 | sed 's/^/SUMS /'; }
df -g . | tail -1; ( time perl -e 'alarm shift; exec @ARGV' 600 "$H/hostbase.sh" image image small ) 2>&1; ls -ls image
image() { "$H/hostbase.sh" boot image "$VMDIR"; }
[ -f image/image.json ] && once image-1
