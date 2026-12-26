# Reads while the host replaces a file, a followed log, names in another case, commands while the host keeps writing.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-u > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
g() { guest $k "$@" 2>&1; }
export UVM_VMM_FS_TRACE=2; begin v; echo 0 > $h/r; g "cat $T/r" > /dev/null
(sleep 1; for i in $(seq 200); do echo $((i + 100)) > $h/r.new; mv $h/r.new $h/r; sleep 0.05; done; touch $h/end) &
g "while ! [ -e $T/end ]; do cat $T/r 2>&1; done" > read.txt; wait; rm $h/end
tr '\0' '0' < read.txt | sed 's/^[0-9][0-9]*$/good/; s,/private/tmp/s/t/,,' | sort | uniq -c | sort -rn | head -4; ok "at last" "$(g "cat $T/r")" 300
echo "=== a log"; : > $h/log
g "tail -n +1 -f $T/log > /private/tmp/followed & sleep 6; kill \$!; cat /private/tmp/followed" > followed.txt & p=$!; sleep 1.5; for i in $(seq 40); do echo "line $i" >> $h/log; sleep 0.03; done; wait $p; ok "followed" "$(cat followed.txt)" "$(cat $h/log)"; diff followed.txt $h/log | tr '\0' '0' | tail -5
echo "=== another case"; echo one > $h/Case.h; mkdir $h/Dir; echo one > $h/Dir/x; g "cat $T/case.h $T/Case.h $T/dir/x" > /dev/null; echo two > $h/Case.h; echo two > $h/Dir/x.new; mv $h/Dir/x.new $h/Dir/x; ok "both names" "$(g "cat $T/case.h $T/Case.h $T/dir/x $T/Dir/x")" "two
two
two
two"
echo "=== commands while the host keeps writing"; (while ! [ -e stop ]; do for i in 1 2 3 4 5 6 7 8 9 10; do echo $i$RANDOM > $h/w$i; done; done) & g "cat $T/w*" > /dev/null
for i in 1 2 3 4 5; do t=$(now); g "cat $T/w* > /dev/null"; python3 -c "import time; print('%.2f s' % (time.time() - $t))"; done; touch stop; wait; rm stop
ok "at last" "$(g "cat $T/w*")" "$(cat $h/w*)"
grep -a "virtio-fs:" vm-v/vmm.err | head -5; grep -a -i panic vm-v/serial.log | head -2
"$B/direct-boot.sh" --stop vm-v > /dev/null 2>&1; none_runs
