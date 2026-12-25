# In 540 the Mac had no 2 MB page left after 363 blocks (726 MB), with 2 GB free and 7 GB of files in memory, and looking for one took so long that the guest stood still.
# How many are there, how long do they take, and does it help to drop the files (purge)?
T=$GITHUB_WORKSPACE/vmm/tools
clang -O2 -o hvmap "$T/hvmap.c" -framework Hypervisor && codesign -f -s - --entitlements "$T/hv.entitlements" hvmap || exit 1
free() { vm_stat | awk '/Pages (free|wired|purgeable)|File-backed/ {gsub("\\.", ""); printf "%s %s %d MB, ", $1, $2, $NF * 4096 / 1048576} END {print ""}'; }
free; ./hvmap count 3072; free; sleep 5; ./hvmap count 3072; time sudo purge; free; ./hvmap count 4096; free
