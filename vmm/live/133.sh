# Direct boot: our process 1 (128's base image) against Apple's launchd with only our agent as its job, plain and with its boot tasks trimmed; and the images' packed size.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
down; for z in "gzip -6" "zstd -3 -T0"; do for f in BaseSystem rec-base; do [ -f "vm/$f.cdr" ] && g=vm/$f.cdr || g=$f.cdr; [ -f "$g" ] && echo "$f, $z: $(perl -e 'alarm 280; exec @ARGV' $z -c "$g" | wc -c) bytes of $(du -k "$g" | cut -f1) KB on disk"; done; done
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
image trim PID1= TRIM=1 JOB=agent DISABLE=. BOOT_ARGS=serial=3; grep -a -E "boot-task|Early boot|Doing boot" vm/serial.log | cut -c1-170 | tail -40
image launchd PID1= EARLY= JOB=agent DISABLE=. BOOT_ARGS=serial=3
for k in base trim launchd; do boot $k $k-1 BOOT_ARGS=serial=0; done
