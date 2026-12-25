# The signature of the host's library cache handed over by three processes, and commands held until it is there (uvm.hold): how long is that, and
# does any program still end early? Against no hold, and recovery the same way. Seven starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60; mkdir -p log
echo 'for i in 1 2 3 4 5 6 7 8; do /sbin/mount > /dev/null 2>&1; echo -n "$? "; /usr/bin/codesign -h > /dev/null 2>&1; echo -n "$? "; done; echo; sleep 2; echo "killed: $(dmesg | grep -c "sending SIGKILL"), signed at $(cat /var/run/uvm-signed), $(dmesg | grep -c "cs_invalid_page") pages without a hash"' > early.sh
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
go() { boot "$1" "${1%%-*}" | grep ROW; python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 60 -- /bin/sh -c "$(cat early.sh)" 2>&1 | sed "s/^/$1: /" | cut -c1-200; down "$1"; }
"$H/hostbase.sh" map 2> /dev/null; go live-0
for r in 1 2; do go live-hold-$r; go rec-$r; MORE_BOOT_ARGS=uvm.hold=0 go live-free-$r; done
