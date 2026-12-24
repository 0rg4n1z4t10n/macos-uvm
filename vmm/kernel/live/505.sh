# The set that could become the default, on a second Mac: everything that needs fewer pages, the kexts that recovery never loads left out, fixups
# and symbol tables done by the VMM (most+link). On the first Mac 4.13 s to the first command against 5.64 (505-lost3.log, three rounds each).
# Then disk images (images): do they work with the kexts left out (kexts), and with the seven for disk images kept (prod)?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=q; turns 4 full kexts+link most+link
images() {
  local d=vm-hfs-$1-i; HELD=1 try "$1" i; [ -s "$d/ready.json" ] || return 1
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 60 -- /bin/sh -c 'cd /tmp; for i in "hdiutil create -size 20m -fs HFS+ -volname a -layout NONE a.dmg" "hdiutil attach -nomount a.dmg" "hdiutil attach -nomount ram://20480" "hdiutil info"; do echo "\$ $i"; $i 2>&1 | tail -20; done' | sed "s/^/IMAGES $1 /"; down "hfs-$1-i"
}
for n in full kexts prod; do images $n; done; cat log/rows.txt
