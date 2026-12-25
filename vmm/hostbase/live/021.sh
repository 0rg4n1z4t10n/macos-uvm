# In 019 one `mount` in live mode printed nothing. Which programs end with a signal, how often, and what the kernel says; the signature in two
# parts against one, and recovery. Seven starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; [ -f rec/boot-uuid ] || "$B/mkbase.sh" rec > mkbase.log 2>&1
unset NET; export LIMIT=60; mkdir -p log
cat > progs.sh <<'P'
for round in 1 2 3; do
  for p in /sbin/mount /bin/ls /bin/ps /bin/date /bin/df /usr/bin/true /usr/bin/id /usr/bin/sw_vers /usr/bin/uname /usr/sbin/sysctl /usr/bin/awk /usr/bin/sed /usr/bin/perl /usr/bin/openssl /usr/bin/ssh /usr/bin/codesign /usr/bin/curl /usr/bin/plutil /usr/bin/hdiutil /usr/bin/log /usr/bin/csrutil /usr/bin/security /usr/bin/xattr /usr/bin/tar /usr/bin/nscurl /usr/sbin/ioreg /usr/sbin/spctl /bin/launchctl /usr/bin/osascript /usr/bin/defaults; do
    [ -x $p ] || continue
    n=$( ($p < /dev/null | wc -c) 2> /dev/null); $p < /dev/null > /dev/null 2>&1 & w=$!; ( sleep 5; kill -9 $w ) 2> /dev/null & k=$!; wait $w 2> /dev/null; s=$?; kill $k 2> /dev/null
    [ $s -lt 128 ] || echo "round $round $p ended with $s"
    [ $p != /sbin/mount ] || echo "round $round mount wrote $n bytes"
  done
done
dmesg | grep -i "code sign\|cs_\|killed\|invalid page\|AMFI" | sort | uniq -c | sort -rn | head -12; cat /var/run/uvm-signed
P
live() { "$H/hostbase.sh" live "$VMDIR"; }
rec() { "$B/direct-boot.sh" rec/disk.img "$VMDIR"; }
go() { echo "== $1"; boot "$1" "${1%%-*}"; python3 "$B/uvmctl.py" --vsock "vm-$1" put progs.sh /tmp/p.sh; python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 200 -- /bin/sh /tmp/p.sh 2>&1 | cut -c1-240; echo "status $?"; down "$1"; }
go live-1; go rec-1; go live-2; go live-3
export CACHE_HASHES=code; "$H/hostbase.sh" map; go live-code-1; go live-code-2; unset CACHE_HASHES; go live-4
