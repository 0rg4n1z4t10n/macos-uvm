# 024 again with everything since, and names in another case.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-t > /dev/null 2>&1; none_runs
tree() { (cd "$1" && find . -type f -exec shasum -a 256 {} + | LC_ALL=C sort | shasum -a 256 | cut -c1-64); }
rm -rf share src look; mkdir -p share src/sub look; for i in $(seq 200); do head -c $((i * i * 97)) /dev/urandom > src/$i; done; cp src/200 "src/sub/a name with spaces"; echo x > "src/sub/Größe"
echo first > look/f; k=u; cp poke share/poke
export SHARES="share=$PWD/share
look=$PWD/look:ro" PORTS="127.0.0.1:8080:80 0:81 0:82"
boot $k "$B/uvm-start" base/disk.img vm-$k; grep -a "port .*->" vm-$k/vmm.err
g() { guest $k "$@" 2>&1; }
python3 "$B/uvmctl.py" --vsock vm-$k put tool /private/tmp/tool
g "mkdir -p $M /private/tmp/l; /sbin/mount_virtiofs share $M; /sbin/mount_virtiofs look /private/tmp/l; chmod 755 /private/tmp/tool"
echo "=== read-only"; ok "read" "$(g "cat /private/tmp/l/f")" first; echo second > look/f; ok "changed" "$(g "cat /private/tmp/l/f")" second; rm look/f; ok "none_runs" "$(g "[ -e /private/tmp/l/f ] || echo none_runs")" none_runs
echo ro > look/r; g "echo x > /private/tmp/l/x; echo y >> /private/tmp/l/r; rm /private/tmp/l/r; cat /private/tmp/l/r; mkdir /private/tmp/l/d"; ls look; cp poke look/poke; ok "a program runs from it" "$(g "/private/tmp/l/poke mounts | wc -l | tr -d ' '")" 2
echo "=== another case"; echo one > share/Case.h; mkdir share/Dir; echo one > share/Dir/x; g "cat $M/case.h $M/Case.h $M/dir/x" > /dev/null; echo two > share/Case.h; echo two > share/Dir/x.new; mv share/Dir/x.new share/Dir/x; ok "both names" "$(g "cat $M/case.h $M/Case.h $M/dir/x $M/Dir/x")" "two
two
two
two"
echo "=== trees"; mkdir share/in share/out; cp -R src/. share/in
g "cd $M; time cp -R in/. out; rm -rf /private/tmp/own; mkdir /private/tmp/own; time tar -c -C in . | tar -x -C /private/tmp/own; mkdir back; time tar -c -C /private/tmp/own . | tar -x -C back" | grep -v "^$\|user\|sys"
w=$(tree src); ok "copied inside" "$(tree share/out)" "$w"; ok "through the VM's disk" "$(tree share/back)" "$w"
echo "=== speed"; g "cd $M; for i in 1 2; do dd if=/dev/zero of=z bs=1m count=200 2>&1 | tail -1; dd if=z of=/dev/null bs=1m 2>&1 | tail -1; rm z; done; mkdir many; time (i=0; while [ \$i -lt 1000 ]; do echo \$i > many/\$i; i=\$((i + 1)); done); time ls -l many | wc -l; time rm -rf many" | grep -v "^$\|user\|sys"
for i in 1 2 3 4; do g "/private/tmp/tool files $M/random$i 5" & done; wait
echo "=== a command's start, with folders and without"; python3 - "$B" vm-$k $M /private/tmp/l <<'P'
import subprocess, sys, time
b, vm, *mounts = sys.argv[1:]
def one():
    t = time.time(); subprocess.run(["python3", b + "/uvmctl.py", "--vsock", vm, "exec", "--", "/usr/bin/true"], check=True); return (time.time() - t) * 1000
def many(): return sorted(one() for _ in range(25))[12]
print("two folders %.1f ms" % many())
subprocess.run(["python3", b + "/uvmctl.py", "--vsock", vm, "exec", "--", "/bin/sh", "-c", "; ".join("umount " + m for m in mounts)])
print("none        %.1f ms" % many())
P
grep -a "virtio-fs:" vm-$k/vmm.err | head -5; grep -a -i panic vm-$k/serial.log | head -3
down $k; none_runs
perl -e 'alarm shift; exec @ARGV' 240 "$W/vmm/hv/tests/mac.sh" 2>&1 | grep -E "^==|CHECK|FAIL|failed|passed|: ok|echo of|round trip|most_files|watch|open files" | tail -40
