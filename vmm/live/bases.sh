# Sourced by live scripts after lib.sh and ci/hfs.sh: base FOLDER [CACHE_HASHES] makes an HFS+ base without Apple's jobs and with early (guest/early.c), if it isn't there.
build || exit 1
export NET=1 KCARGS="serial=0 delay_above_gb=1 nbuf=2048"; eval "$(sed -n '/^mounted()/,/^}/p; /^hfsimage()/p' "$W/vmm/live/166.sh")"
"$B/get-basesystem.sh"; export WARM=$W/vmm/guest/warm/24H241.txt; mkdir -p log
[ -f kit/boot.kc ] || { VMM_CORE=/usr/bin/true "$B/direct-boot.sh" BaseSystem.cdr kit > /dev/null; python3 "$W/vmm/guest/netkey.py" kit/boot.kc "$KEY"; }
withjobs() { sudo env KEEP='^nothing$' "$W/vmm/recovery/jobs.sh" "$PWD/mnt" jobs > jobs.spec; for f in early early-kill; do printf 'file\t%s\t/usr/local/uvm/%s\t755\n' "$W/vmm/guest/build/$f" $f >> jobs.spec; done; EXTRA=$PWD/jobs.spec hfsimage "$1"; }
base() { [ -f "$1/disk.img" ] || CACHE_HASHES=${2:-later} mounted withjobs "$1"; cat "$1/disk.img" > /dev/null; }
