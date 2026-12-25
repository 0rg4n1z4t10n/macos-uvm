#now
# In 540 the Mac had no 2 MB page left after 363 blocks (726 MB), with 2 GB free and 7 GB of files in memory, and looking for one took so long that the guest stood still.
# How many are there, how long do they take, and does it help to drop the files (purge)?
pkill -f cmd-540.sh; sleep 1; for p in $(pgrep -f uvm-vmm-core); do sudo kill -QUIT "$p"; done; for _ in $(seq 40); do pgrep -f uvm-vmm-core > /dev/null || break; sleep 0.5; done; pgrep -fl uvm-vmm-core
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvmap "$T/hvmap.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvmap || exit 1
free() { vm_stat | awk '/Pages (free|wired|purgeable)|File-backed/ {gsub("\\.", ""); printf "%s %s %d MB, ", $1, $2, $NF * 4096 / 1048576} END {print ""}'; }
free; ./hvmap count 3072; free; sleep 5; ./hvmap count 3072; time sudo purge; free; ./hvmap count 4096; free
