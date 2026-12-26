# 021 with the VMM telling names from open contents, and a program that keeps a file open.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
[ -f share/large ] || { mkdir -p share; dd if=/dev/urandom of=share/large bs=1048576 count=20 2> /dev/null; }
"$B/direct-boot.sh" --stop vm-c > /dev/null 2>&1; none_runs; begin b
g() { guest b "$@" 2>&1; }
g "$P mounts; $P write $T/w 128 512 1024 4096 100000; cd $M; time cp large t/2; cat large > t/3; tar -c large | tar -x -C t; dd if=large of=t/4 bs=8m; dd if=t/2 of=/dev/null bs=1m" | grep -v "^$\|^user\|records"
for f in 2 3 4 large; do cmp share/large share/t/$f && echo "ok   $f is the same"; done
h=share/t
see() { ok "$1" "$(g "$2")" "$3"; }
for wait in 0 0.05 0.2; do
  echo "=== $wait s after the change"
  echo first > $h/a; see "a new file" "cat $T/a" first
  echo other > $h/a; sleep $wait; see "same size" "cat $T/a" other
  echo "rather longer" > $h/a; sleep $wait; see "longer" "cat $T/a" "rather longer"
  echo s > $h/a; sleep $wait; see "shorter" "cat $T/a" s
  echo t >> $h/a; sleep $wait; see "appended" "cat $T/a" "s
t"
  echo fourth > $h/a.new; mv $h/a.new $h/a; sleep $wait; see "replaced" "cat $T/a" fourth
  rm $h/a; sleep $wait; see "removed" "cat $T/a; [ -e $T/a ] && echo there" "cat: $T/a: No such file or directory"
  echo again > $h/a; sleep $wait; see "made again" "cat $T/a" again
  mkdir -p $h/d/e; echo x > $h/d/e/x; see "in a folder" "cat $T/d/e/x" x
  mv $h/d $h/d2; mkdir -p $h/d/e; echo y > $h/d/e/x; sleep $wait; see "another folder" "cat $T/d/e/x $T/d2/e/x" "y
x"
  rm -r $h/d $h/d2; sleep $wait; see "no folder" "ls -d $T/d $T/d2 2> /dev/null" ""
  ln -s a $h/l; see "a link" "cat $T/l" again; ln -sf b $h/l; echo bee > $h/b; sleep $wait; see "another link" "cat $T/l" bee; rm $h/a $h/b $h/l
done
echo "=== how soon"; echo 0 > $h/n; g "cat $T/n" > /dev/null
python3 - "$h/n" <<'P' &
import sys, time
for i in range(1, 41):
    open(sys.argv[1], "w").write("%d %.6f\n" % (i, time.time())); time.sleep(0.05)
P
g "i=0; while [ \$i -lt 400 ]; do cat $T/n; i=\$((i + 1)); done" | uniq -c | awk '{print $2, $1}' | tr '\n' ' '; echo; wait
echo "=== many"; mkdir $h/m; for i in $(seq 3000); do echo $i > $h/m/$i; done; g "cat $T/m/* | md5"; for i in $(seq 3000); do echo $((i * 7)) > $h/m/$i; done; t=$(now); w=$(cat $h/m/* | md5)
for _ in $(seq 15); do [ "$(g "cat $T/m/* | md5")" = "$w" ] && break; done; python3 -c "import time; print('all 3000 new after %.2f s' % (time.time() - $t))"; ok "3000 changed" "$(g "cat $T/m/* | md5")" "$w"
echo "=== a log that the host writes and the guest follows"; : > $h/log
g "tail -f $T/log > /private/tmp/followed & sleep 3; kill \$!; cat /private/tmp/followed" > followed.txt & sleep 0.7; for i in $(seq 40); do echo "line $i" >> $h/log; sleep 0.03; done; wait $!; ok "followed" "$(cat followed.txt)" "$(cat $h/log)"
echo "=== an open file, changed and replaced"; echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & sleep 0.4; echo two > $h/o; wait $!; ok "changed" "$(cat open.txt)" "one
two
two"
echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & sleep 0.4; echo two > $h/o.new; mv $h/o.new $h/o; wait $!; ok "replaced" "$(cat open.txt)" "one
one
two"
grep -a "virtio-fs:" vm-b/vmm.err | head; grep -a -i panic vm-b/serial.log | head -2
