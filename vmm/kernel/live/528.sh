# In 526 the new set with mbuf_pool=64 ran first, and 3 of 8 large downloads never connected in 75 s; the product's set took all 8 in half the time. Is it the setting, or was
# it the first start and the server's queue of 5 connections (now 128)? The same with nothing but the setting between them, each first once.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest; n=0
flood() {
  n=$((n + 1)); local d=vm-hfs-$1-f$n host; HELD=1 try "$1" "f$n"; [ -s "$d/ready.json" ] || return 1
  host=$(ifconfig | awk '/^bridge/ {b = 1} b && $1 == "inet" {print $2; exit}'); echo "host $host"
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 280 -- /bin/sh -c "u=http://$host:8977; w='%{http_code} %{size_download} bytes %{time_connect} %{time_total} s\n'
    get() { i=0; while [ \$i -lt \$1 ]; do curl -s -m 200 -o /dev/null -w \"\$w\" \$u/\$2 & i=\$((i + 1)); done; wait; }
    s=\$(date +%s); get 8 400 | sort | uniq -c; echo 8 of 400 MB \$((\$(date +%s) - s)) s
    s=\$(date +%s); get 40 20 | cut -d' ' -f1-3 | sort | uniq -c; echo 40 of 20 MB \$((\$(date +%s) - s)) s
    curl -s -o /private/tmp/f \$u/100; s=\$(date +%s); for i in 1 2 3 4; do curl -s -T /private/tmp/f \$u/x & done; wait; echo 4 uploads of 100 MB \$((\$(date +%s) - s)) s
    /usr/sbin/netstat -m 2>/dev/null | head -20; /usr/sbin/sysctl kern.ipc.nmbclusters" 2>&1 | sed "s/^/FLOOD $1-$n /"
  sudo python3 "$B/uvmctl.py" --vsock "$d" exec --timeout 30 -- /bin/sh -c '/usr/sbin/netstat -s -p tcp | grep -iE "retransmit|drop|timeout|listen"; /usr/bin/uptime'; down "hfs-$1-f$n"
}
python3 "$T/flood.py" 8977 > flood.txt & server=$!; sleep 1; echo "sent: $(head -1 flood.txt)"
flood new+ready; flood new+ready+pool; flood new+ready+pool; flood new+ready; kill "$server"; cat log/rows.txt
