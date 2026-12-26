#!/bin/bash
# uvm-start and direct-boot.sh start the same VM for each version of macOS and each way to ask for one, on Linux with a program in the VMM's place that says how it was called.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
mkdir -p "$d"/{inc/sys,bin,base}
cat > "$d/inc/sys/sysctl.h" <<'END'
#include <sys/param.h>
enum { CTL_KERN, KERN_PROC, KERN_PROC_ALL, MAXCOMLEN = 16 };
struct kinfo_proc { struct { char p_comm[17]; } kp_proc; };
static inline int sysctl(int *a, int b, void *c, size_t *d, void *e, size_t f) { (void)a, (void)b, (void)c, (void)e, (void)f; *d = 0; return 0; }
END
cc -std=gnu11 -Wall -Wextra -g -fsanitize=address,undefined -D_GNU_SOURCE -Dst_mtimespec=st_mtim -I"$d/inc" -o "$d/bin/uvm-start" "$here/../tools/uvm-start.c"
export ASAN_OPTIONS=detect_leaks=0
cp "$here"/../ci/{direct-boot.sh,stopvmm.sh,uvmctl.py} "$here"/toggles.{tsv,awk} "$here/../kernel/sets/product.txt" "$d/bin"; mv "$d/bin/product.txt" "$d/bin/kexts.txt"
cat > "$d/bin/uvm-vmm-core" <<'END'
#!/bin/bash
{ printf '%s\n' "$@"; env | grep ^UVM_ | sort; } | awk '$0 == "-s" { getline x; print "-s " x; next } { print }' | sort | sed "s|$PWD|VM|g; s|line\.img|line|; s|^UVM_VMM_SYSTEM_ID=.*|ID|; /^UVM_VMM_READY=$/d" > "$SAID"
END
chmod +x "$d/bin/uvm-vmm-core"
export VMM_CORE=$d/bin/uvm-vmm-core FOREGROUND=1
echo disk > "$d/base/disk.img"; echo kernel > "$d/base/boot.kc"; echo media=11111111-2222-3333-4444-555555555555 > "$d/base/boot-uuid"; mkdir "$d/folder"
echo key > "$d/base/boot-net.kc"; printf key > "$d/base/boot-net.key"
n=0
both() { # WHAT NAME=VALUE...
  local what=$1 a=0 b=0; shift; rm -rf "$d"/{one,two,c.txt,sh.txt}
  env SAID="$d/c.txt" "$@" "$d/bin/uvm-start" "$d/base/disk.img" "$d/one" > "$d/c.out" 2>&1 || a=$?
  env SAID="$d/sh.txt" "$@" "$d/bin/direct-boot.sh" "$d/base/disk.img" "$d/two" > "$d/sh.out" 2>&1 || b=$?
  [ $a = $b ] || { echo "FAIL $what: exit $a and $b"; head -5 "$d"/{c,sh}.out; exit 1; }
  if [ $a != 0 ]; then cat "$d/c.out" > "$d/c.txt"; return; fi
  cmp -s "$d/c.txt" "$d/sh.txt" || { echo "FAIL $what:"; diff "$d/c.txt" "$d/sh.txt" | head -20; exit 1; }
  n=$((n + 1))
}
has() { grep -qF -- "$1" "$d/c.txt" || { echo "FAIL: no '$1' in:"; cat "$d/c.txt"; exit 1; }; }
hasnt() { ! grep -qF -- "$1" "$d/c.txt" || { echo "FAIL: '$1' in:"; cat "$d/c.txt"; exit 1; }; }
for v in 10.8.5 10.12.6 10.13.6 10.15.7 11.0.1 11.7.11 12.4 13.0 14.7 15.0 15.8.5 26.7.5 26.9 99.1 ""; do
  if [ -n "$v" ]; then echo "{\"macOS\": \"$v\", \"cache_hashes\": \"later\"}" > "$d/base/image.json"; else rm "$d/base/image.json"; fi
  both "$v"
  case $v in 10.*) has "3,ahci-hd,"; has uvm.line=disk; hasnt virtio; has UVM_VMM_CACHE_LATER=0; has UVM_VMM_FAST_IPI=1 ;; 99.1) has "3,virtio-blk,"; hasnt FAST_IPI ;; *) has "3,virtio-blk,"; has UVM_VMM_FAST_IPI=1; hasnt uvm.line ;; esac
  case $v in 10.8.5|10.12.6) has UVM_VMM_CPU_MODEL=306a9 ;; *) hasnt CPU_MODEL ;; esac
  both "$v, its own settings" TRIM=0 UVM_VMM_KEXTS= UVM_VMM_FAST_IPI= BOOT_ARGS=serial=3 MORE_BOOT_ARGS=uvm.x=1; has "serial=3 uvm.x=1"; hasnt FAST_IPI; has UVM_VMM_TRIM=0
  both "$v, one processor" CPUS=1 FRESH_MEMORY=0; has ",serial=0"; has UVM_VMM_FRESH_MEMORY=0
  both "$v, less memory at the start and the symbols kept" UVM_VMM_LOWMEM= UVM_VMM_LINKEDIT=
  both "$v, the stock kernel's checks" UVM_VMM_SECURE=1; hasnt NOT_LOADED
  both "$v, disks" DISKS="$d/base/disk.img:ro"
  both "$v, a network key" NETKEY=key
  both "$v, a folder" SHARES="src=$d/folder:ro"
  case $v in 10.*|11.*|12.*) has "no driver for shared folders" ;; 13.*|15.*|26.7.5) has virtio-fs,ro ;; esac
done
echo "uvm-start and direct-boot.sh start the same VM in $n cases"
