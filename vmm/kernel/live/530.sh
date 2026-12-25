# The kexts that nosandbox.txt and the runner's list leave out: who among the rest links against them? The VMM keeps those, and so it kept the sandbox in 529.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
for l in nosandbox runner; do python3 "$W/vmm/kernel/kcplist.py" kit/boot.kc --needs "$W/vmm/kernel/sets/$l.txt" | sed "s/^/NEEDS $l: /"; done
