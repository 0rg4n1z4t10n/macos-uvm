# The kernel ends hardened programs that use a page of the library cache before its whole signature is there. How many, as it is and with the VMM's
# change (UVM_VMM_KILL_UNSIGNED), and what a start takes, for the host's files and recovery's. Nine starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60; mkdir -p log; "$H/hostbase.sh" map 2> /dev/null
cat > early.sh <<'P'
cd /tmp; i=0
for p in /sbin/mount /bin/ps /bin/df /usr/bin/codesign /usr/bin/plutil /usr/bin/log /usr/bin/security /usr/sbin/ioreg /usr/sbin/spctl /bin/launchctl /usr/bin/openssl /usr/bin/hdiutil /usr/bin/xattr /usr/bin/csrutil /usr/bin/tar /usr/bin/curl; do
  [ -x $p ] || continue
  for n in 1 2; do i=$((i + 1)); ( $p -h > /dev/null 2>&1 < /dev/null; s=$?; [ $s -lt 128 ] || echo "$p:$s" > end.$i ) & done
done; wait
echo "$i programs, ended by a signal: $(cat end.* 2> /dev/null | tr '\n' ' ')"; sleep 2; echo "signed at $(cat /var/run/uvm-signed), $(dmesg | grep -c 'sending SIGKILL') times SIGKILL, up $(sysctl -n kern.boottime | cut -c1-30)"
P
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
go() { boot "$1" "${1%%-*}" | grep "ROW\|without a hash"; python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 60 -- /bin/sh -c "$(cat early.sh)" 2>&1 | sed "s/^/$1: /" | cut -c1-300; down "$1"; }
go live-0; for r in 1 2; do UVM_VMM_KILL_UNSIGNED=1 go live-kill-$r; go live-$r; UVM_VMM_KILL_UNSIGNED=1 go rec-kill-$r; go rec-$r; done
