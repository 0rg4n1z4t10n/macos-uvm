# The rest of 029's first part: 40 programs at once as the first command of a VM on the host's files. Five starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1;
unset NET; export LIMIT=60; mkdir -p log
live() { "$H/hostbase.sh" live "$VMDIR"; }
ask() { python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 40 -- /bin/sh -c "$2" 2>&1 | sed "s/^/$1: /" | cut -c1-200; }
for f in early early-kill; do printf 'file\t%s\t/usr/local/uvm/%s\t755\n' "$W/vmm/guest/build/$f" $f; done > early.spec; export EXTRA=$PWD/early.spec; "$H/hostbase.sh" map 2> /dev/null
early() { WEB="/usr/local/uvm/early $2" boot live-$1 live | grep "ROW\|commands wait" | cut -c1-120; tail -1 vm-live-$1/ready.json | cut -c1-900; ask live-$1 "dmesg | grep -c 'sending SIGKILL'"; down live-$1; }
for r in 2 3 4 5; do early goes-$r $r; done; MORE_BOOT_ARGS=uvm.hold=0 UVM_VMM_KILL_UNSIGNED=1 early ends-3 3
