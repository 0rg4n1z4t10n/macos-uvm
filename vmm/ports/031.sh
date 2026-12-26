# 028's kinds of change with one step less for each name, reads while the host replaces a file, and thousands of files.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-n > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
export UVM_VMM_FS_TRACE=2; begin o
g() { guest o "$@" 2>&1; }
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
watch() { # TITLE COMMAND
  echo 0 > $h/r; g "cat $T/r" > /dev/null; echo "=== $1"
  (sleep 1; for i in $(seq 60); do eval "$2"; sleep 0.05; done; touch $h/end) &
  g "while ! [ -e $T/end ]; do cat $T/r 2>&1; done" > read.txt; wait; rm -f $h/end
  tr '\0' '0' < read.txt | sed 's/^[0-9][0-9]*$/good/; s,/private/tmp/s/t/,,' | sort | uniq -c | sort -rn | head -4; echo "different: $(grep -a '^[0-9][0-9]*$' read.txt | sort -u | wc -l)"
}
watch "replaced" 'echo $((i + 100)) > $h/r.new; mv $h/r.new $h/r'; ok "at last" "$(g "cat $T/r")" 160
watch "changed in place" 'echo $((i + 100)) > $h/r'; ok "at last" "$(g "cat $T/r")" 160
echo "=== a log that the host writes and the guest follows"; : > $h/log
g "tail -f $T/log > /private/tmp/followed & sleep 3; kill \$!; cat /private/tmp/followed" > followed.txt & p=$!; sleep 0.7; for i in $(seq 40); do echo "line $i" >> $h/log; sleep 0.03; done; wait $p; ok "followed" "$(cat followed.txt)" "$(cat $h/log)"
echo "=== an open file, changed and replaced"; echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & p=$!; sleep 0.4; echo two > $h/o; wait $p; ok "changed" "$(cat open.txt)" "one
two
two"
echo one > $h/o; g "exec 5< $T/o; cat $T/o; sleep 1; cat <&5; cat $T/o" > open.txt & p=$!; sleep 0.4; echo two > $h/o.new; mv $h/o.new $h/o; wait $p; ok "replaced" "$(cat open.txt)" "one
one
two"
for n in 300 3000; do
  mkdir -p $h/m; for i in $(seq $n); do echo $i > $h/m/$i; done; sleep 1; echo "=== $n files"; g "cd $T/m; cat * | md5" > /dev/null
  l=$(wc -l < vm-o/vmm.err)
  python3 - "$h/m" $n <<'P'
import sys
for i in range(1, int(sys.argv[2]) + 1): open("%s/%d" % (sys.argv[1], i), "w").write("%d\n" % (i * 7))
P
  w=$(cd $h/m; cat * | md5); t=$(now); g true; python3 -c "import time; print('settled after %.2f s' % (time.time() - $t))"
  ok "changed" "$(g "cd $T/m; cat * | md5")" "$w"; tail -n +$((l + 1)) vm-o/vmm.err | grep -a "fs changes" | head; rm -r $h/m; sleep 1
done
grep -a "virtio-fs:" vm-o/vmm.err | head -5; grep -a -i panic vm-o/serial.log | head -2
"$B/direct-boot.sh" --stop vm-o > /dev/null 2>&1; none_runs
echo "=== native publish tests"; cd "$W/vmm/hv"; grep -n "mac.sh" -r tests/*.sh README.md | head -3; bash tests/mac.sh publish 2>&1 | tail -15
