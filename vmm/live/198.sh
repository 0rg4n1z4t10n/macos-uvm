# Last, because two Macs were lost in hvbench: what one exit costs, then how several vCPUs map memory together.
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
[ -f log/198-lost1.log ] && { echo "a Mac was lost here; not again"; exit 0; }
./hvbench -t 40 -n 20000 -r run exit; sleep 8; ./hvbench -t 40 -m 128 -r run par
