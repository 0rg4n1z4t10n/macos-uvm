# Large entries in the guest's tables: earlier starts with them lost their Mac. In small steps, so that the log says how far it came.
step() { echo; echo "== $(date -u +%T) hvbench $*"; ./hvbench -t 60 "$@"; sleep 15; }
for mb in 2 32 256 1024; do step -m $mb -b superpage-2M -r run mem; done
