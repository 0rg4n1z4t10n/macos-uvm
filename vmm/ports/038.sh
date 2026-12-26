# 031's kinds of change with the last version.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-w > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
export UVM_VMM_FS_TRACE=2; begin x
g() { guest x "$@" 2>&1; }
see() { ok "$1" "$(g "$2")" "$3"; }
for wait in 0 0.1; do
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
echo "=== a log that the host writes and the guest follows"; : > $h/log
g "tail -n +1 -f $T/log > /private/tmp/followed & sleep 6; kill \$!; wait 2> /dev/null; cat /private/tmp/followed" 2> /dev/null > followed.txt & p=$!; sleep 1.5; for i in $(seq 40); do echo "line $i" >> $h/log; sleep 0.03; done; wait $p; ok "followed" "$(cat followed.txt)" "$(cat $h/log)"
echo "=== an open file, changed and replaced"; echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & p=$!; sleep 0.4; echo two > $h/o; wait $p; ok "changed" "$(cat open.txt)" "one
two
two"
echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & p=$!; sleep 0.4; echo two > $h/o.new; mv $h/o.new $h/o; wait $p; ok "replaced" "$(cat open.txt)" "one
one
two"
grep -a "virtio-fs:" vm-x/vmm.err | head -5; grep -a -i panic vm-x/serial.log | head -2
"$B/direct-boot.sh" --stop vm-x > /dev/null 2>&1; none_runs
