# Is the base the same on another Mac with the same macOS? Compare "system" and SUMS with 013's. No VM.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1
hostname; sw_vers; sysctl -n machdep.cpu.brand_string
base=$("$H/hostbase.sh" map); cat "$base/image.json"; "$H/hostbase.sh" recipe
( time "$H/build/hostfs" sums "$base/disk.map" full.sums ) 2>&1 | grep real
wc -l full.sums; grep -v "/vmm/\|/out/" full.sums | shasum -a 256 | sed 's/^/SUMS /'
