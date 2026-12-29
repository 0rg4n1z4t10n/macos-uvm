#!/bin/bash
# machine.sh [-c PROCESSORS] [-m MB] [-t SECONDS] FOLDER COMMAND: runs COMMAND in FOLDER on an emulated arm64 machine that can run VMs itself:
# QEMU without help of the processor, Linux with KVM in it. FOLDER is copied; only the output comes back.
# Env: KERNEL (an arm64 Linux kernel with KVM), BUSYBOX (a static arm64 busybox).
set -euo pipefail
cpus=2 mem=6144 seconds=120
while getopts c:m:t: o; do case $o in c) cpus=$OPTARG ;; m) mem=$OPTARG ;; t) seconds=$OPTARG ;; *) exit 2 ;; esac; done
shift $((OPTIND - 1))
work=$(mktemp -d "${TMPDIR:-/tmp}/machine.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/root/{bin,dev,proc,sys,tmp}
cp "$BUSYBOX" "$work/root/bin/busybox"
ln -s busybox "$work/root/bin/sh"
cp -rL "$1" "$work/root/w"
cat > "$work/root/init" <<END
#!/bin/sh
/bin/busybox mount -t devtmpfs d /dev; /bin/busybox --install -s /bin
mount -t proc p /proc; mount -t sysfs s /sys; mount -t tmpfs t /tmp; mkdir -p /dev/shm; mount -t tmpfs t /dev/shm
echo 1 > /proc/sys/vm/overcommit_memory; ip link set lo up; cd /w
($2) < /dev/null
echo "machine: exit \$?"
reboot -f
END
chmod +x "$work/root/init"
(cd "$work/root" && find . | cpio -o -H newc 2> /dev/null) > "$work/initrd"
rm -rf "$work/root"
order=multi; [ "$(uname -m)" = x86_64 ] || order=single
timeout "$seconds" qemu-system-aarch64 -M virt,virtualization=on,gic-version=3 -cpu max,cntfrq=24000000,lpa2=off,sve=off,pauth-impdef=on \
  -smp "$cpus" -m "$mem" -accel tcg,thread=$order -kernel "$KERNEL" -initrd "$work/initrd" -nographic -no-reboot -nic none \
  -append "arm64.nomops console=ttyAMA0 quiet loglevel=4 rdinit=/init panic=-1 mitigations=off nokaslr" < /dev/null | tr -d '\r'
