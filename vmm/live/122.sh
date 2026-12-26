# The library cache with only its often read parts unpacked, against packed and unpacked, from process 1's load (seen on the serial console) to the first command; and AMFI's strings.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
strings -a /System/Library/KernelCollections/BootKernelExtensions.kc | grep -a -B400 -A200 "bailing out because of restricted" > log/amfi-strings.txt; wc -l log/amfi-strings.txt
image hot HOTRAW=1; image plain; image dyld UNCOMPRESS=System/Library/dyld
for k in hot plain dyld plain dyld hot dyld hot plain; do i=$((i + 1)); boot $k $k-$i; done
