# What the host changes, with names looked up again after .uvm-forget; also while a program in the guest reads all the time.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
[ -f share/large ] || { mkdir -p share; dd if=/dev/urandom of=share/large bs=1048576 count=20 2> /dev/null; }
"$B/direct-boot.sh" --stop vm-e > /dev/null 2>&1; none_runs; begin f
g() { guest f "$@" 2>&1; }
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
echo "=== read all the time while the host replaces and changes it"; echo 0 > $h/r; g "cat $T/r" > /dev/null
(sleep 1; for i in $(seq 60); do echo $i > $h/r.new; mv $h/r.new $h/r; sleep 0.03; echo $i.5 > $h/r; sleep 0.03; done) &
g "i=0; while [ \$i -lt 600 ]; do cat $T/r 2>&1; i=\$((i + 1)); done" > read.txt; wait; echo "good $(grep -c '^[0-9.]*$' read.txt), different $(grep '^[0-9.]*$' read.txt | sort -u | wc -l), errors $(grep -vc '^[0-9.]*$' read.txt): $(grep -v '^[0-9.]*$' read.txt | tr '\0' '0' | sort | uniq -c | head -4)"; ok "at last" "$(g "cat $T/r")" 60.5
echo "=== how soon"; echo 0 > $h/n; g "cat $T/n" > /dev/null
python3 - "$h/n" <<'P' &
import sys, time
for i in range(1, 41):
    open(sys.argv[1], "w").write("%d %.6f\n" % (i, time.time())); time.sleep(0.05)
P
g "i=0; while [ \$i -lt 400 ]; do cat $T/n; i=\$((i + 1)); done" | uniq -c | awk '{print $2, $1}' | tr '\n' ' '; echo; wait
echo "=== many"; mkdir $h/m; for i in $(seq 3000); do echo $i > $h/m/$i; done; g "cat $T/m/* | md5"; for i in $(seq 3000); do echo $((i * 7)) > $h/m/$i; done; t=$(now); w=$(cat $h/m/* | md5)
g true; python3 -c "import time; print('3000 passed on after %.2f s' % (time.time() - $t))"; ok "3000 changed" "$(g "cat $T/m/* | md5")" "$w"
echo "=== a log that the host writes and the guest follows"; : > $h/log
g "tail -f $T/log > /private/tmp/followed & sleep 3; kill \$!; cat /private/tmp/followed" > followed.txt & sleep 0.7; for i in $(seq 40); do echo "line $i" >> $h/log; sleep 0.03; done; wait $!; ok "followed" "$(cat followed.txt)" "$(cat $h/log)"
echo "=== an open file, changed and replaced"; echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & sleep 0.4; echo two > $h/o; wait $!; ok "changed" "$(cat open.txt)" "one
two
two"
echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & sleep 0.4; echo two > $h/o.new; mv $h/o.new $h/o; wait $!; ok "replaced" "$(cat open.txt)" "one
one
two"
grep -a "virtio-fs:" vm-f/vmm.err | head; grep -a -i panic vm-f/serial.log | head -2
