# What is left between the kernel and the first command with kernel messages off serial: dyld without libignition, 2 GB of memory; three boots each, interleaved.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
image quiet UNCOMPRESS=System/Library/dyld BOOT_ARGS="serial=0"
t() { case $1 in quiet) boot quiet quiet-$2 BOOT_ARGS="serial=0" ;; noign) boot quiet noign-$2 BOOT_ARGS="serial=0 dyld_flags=0x8" ;; 2g) boot quiet 2g-$2 MEM=2G BOOT_ARGS="serial=0" ;; both) boot quiet both-$2 MEM=2G BOOT_ARGS="serial=0 dyld_flags=0x8" ;; esac; }
for k in noign 2g both; do t $k a; done; for k in both quiet noign 2g; do t $k b; done; for k in 2g noign both quiet; do t $k c; done
