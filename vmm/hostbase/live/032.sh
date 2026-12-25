# Apple's launchd panics on the host's files because its "fsck" task fails; with recovery's files it says "BaseSystem environment starting" and skips
# that. A: what tells it so (a path that recovery has and a whole macOS lacks), and does that path alone settle it? B: or a stand-in for fsck? No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1; [ -s rec/disk.img ] || "$B/mkbase.sh" rec > mkbase.log 2>&1 || { tail -20 mkbase.log; exit 1; }
unset NET; export LIMIT=60 BOOT_ARGS="serial=3 -v delay_above_gb=1 nbuf=1024 lq_nslots=2"; mkdir -p log mnt32
lipo -thin x86_64 /sbin/launchd -output launchd.thin 2> /dev/null || cp /sbin/launchd launchd.thin
strings -a launchd.thin | grep -i "basesystem\|Installation" | sort -u | cut -c1-160 | head -30
cat > paths.py <<'P'
import re, sys
found = set(re.findall(rb"(?<=\0)/[A-Za-z][A-Za-z0-9 _./-]{3,100}(?=\0)", open("launchd.thin", "rb").read()))
for name in sys.argv[1:]:
    with open(name, "rb") as f:
        tail = b""
        while (data := f.read(1 << 26)):
            found.update(m for m in re.findall(rb"(?<=\0)/[A-Za-z][A-Za-z0-9 _./-]{0,90}(?:BaseSystem|Base System|Installation|rc\.cdrom|rc\.install)[A-Za-z0-9 _./-]{0,60}(?=\0)", tail + data))
            tail = data[-300:]
print("\n".join(sorted(p.decode() for p in found)))
P
C=/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld; time python3 paths.py $C/dyld_shared_cache_x86_64h $C/dyld_shared_cache_x86_64h.0[1-6] > paths.txt; wc -l < paths.txt; grep -i "base.\?system\|Installation" paths.txt
hdiutil attach -readonly -nobrowse -mountpoint "$PWD/mnt32" rec/disk.img > /dev/null; echo "== in recovery only:"
while read -r p; do [ -e "mnt32$p" ] && [ ! -e "$p" ] && echo "$p"; done < paths.txt | tee only.txt
while read -r p; do if [ -d "mnt32$p" ]; then printf 'dir\t%s\n' "$p"; else printf 'file\t%s\t%s\n' "$PWD/mnt32$p" "$p"; fi; done < only.txt > marks.spec
printf '#!/bin/sh\n[ "$1" = -qL ] || exec /sbin/fsck.apple "$@"\n' > fsck.sh
printf 'file\t/sbin/fsck\t/sbin/fsck.apple\t755\nfile\t%s\t/sbin/fsck\t755\n' "$PWD/fsck.sh" > fsck.spec
for v in marks fsck; do EXTRA=$PWD/$v.spec "$H/hostbase.sh" map 2>&1 | tail -1; done; hdiutil detach "$PWD/mnt32" > /dev/null
live() { "$H/hostbase.sh" live "$VMDIR"; }
over() { boot $1 live | grep ROW | cut -c1-60; python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 40 -- /bin/sh -c 'kill -USR1 1; sleep 12; ps ax -o pid,ppid,comm | head -30' 2>&1 | sed "s/^/$1: /" | cut -c1-160
  python3 "$B/uvmctl.py" --vsock "vm-$1" exec --timeout 20 -- /bin/sh -c 'echo "answers after it, process 1: $(ps -p 1 -o comm=)"; launchctl print system | grep -c uvm; sw_vers -buildVersion' 2>&1 | sed "s/^/$1: /"
  tr -d '\r' < "vm-$1/serial.log" | grep -v "^$" | sed -n '/hello, launchd/,$p' | cut -c1-240 | head -60; cp "vm-$1/serial.log" "log/serial-over-$1.log"; down $1; }
for v in marks fsck; do EXTRA=$PWD/$v.spec over live-$v; done
