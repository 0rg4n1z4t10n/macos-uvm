# 016's recovery base lacked the folders in /System/Volumes, so its starts ended early: recovery again, in turns with live. Four starts.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; rm -rf rec; "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
export NET=1 NETKEY=$KEY LIMIT=60
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
"$H/hostbase.sh" map; VMDIR=vm-none VMM_CORE=/usr/bin/true rec > /dev/null 2>&1
for k in rec-a live-a rec-b live-b; do boot $k ${k%-*}; guest $k 'mount | wc -l; ls /var/run | head -3; date'; down $k; done
