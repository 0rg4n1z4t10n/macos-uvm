# Services that load while process 1 is still making the file tree, beside reading ahead (125's images) and neither.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
down; make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -i -E "error|warning"
export UNCOMPRESS=System/Library/dyld
image gate WARM=$OUT/warm.txt OC_FLAGS="--own-net-entitlement $KEY"; uc exec -- /bin/sh -c "ps ax; cat /var/run/uvm-init.txt"
for k in gate warm warm gate gate warm; do i=$((i + 1)); web $k $k-w$i; done
