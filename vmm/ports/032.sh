# Eight names at a time; the requests around each read that fails; what a followed log misses.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-o > /dev/null 2>&1; none_runs; h=share/t; mkdir -p $h
export UVM_VMM_FS_TRACE=2; begin p
g() { guest $k "$@" 2>&1; }
for n in 300 3000; do
  mkdir -p $h/m; for i in $(seq $n); do echo $i > $h/m/$i; done; sleep 1; echo "=== $n files"; g "cd $T/m; cat * | md5" > /dev/null
  l=$(wc -l < vm-$k/vmm.err)
  python3 - "$h/m" $n <<'P'
import sys
for i in range(1, int(sys.argv[2]) + 1): open("%s/%d" % (sys.argv[1], i), "w").write("%d\n" % (i * 7))
P
  w=$(cd $h/m; cat * | md5); t=$(now); g true; python3 -c "import time; print('settled after %.2f s' % (time.time() - $t))"
  ok "changed" "$(g "cd $T/m; cat * | md5")" "$w"; tail -n +$((l + 1)) vm-$k/vmm.err | grep -a "fs changes" | head; rm -r $h/m; sleep 1
done
echo "=== a log"; : > $h/log
g "tail -f $T/log > /private/tmp/followed & sleep 3; kill \$!; cat /private/tmp/followed" > followed.txt & p=$!; sleep 0.7; for i in $(seq 40); do echo "line $i" >> $h/log; sleep 0.03; done; wait $p; diff followed.txt $h/log | tr '\0' '0' | head -20
"$B/direct-boot.sh" --stop vm-p > /dev/null 2>&1; none_runs
export UVM_VMM_FS_TRACE=1; begin q; echo 0 > $h/r; g "cat $T/r" > /dev/null
(sleep 1; for i in $(seq 60); do echo $((i + 100)) > $h/r.new; mv $h/r.new $h/r; sleep 0.05; done; touch $h/end) &
g "while ! [ -e $T/end ]; do cat $T/r 2>&1; done" > read.txt; wait
tr '\0' '0' < read.txt | sed 's/^[0-9][0-9]*$/good/; s,/private/tmp/s/t/,,' | sort | uniq -c | sort -rn | head -4
grep -a "fs request\|fs changes" vm-q/vmm.err | sed 's/uvm-vmm: fs //' | cut -c1-90 > requests.txt
echo "opens that failed: $(grep -c "request 14 .*error [1-9]" requests.txt)"; grep -B12 -A3 "request 14 .*error [1-9]" requests.txt | tail -60
echo "GETATTR that failed: $(grep -c "request 3 .*error [1-9]" requests.txt)"; echo "others:"; grep "error [1-9]" requests.txt | awk '{print $2, $NF, $0}' | sed 's/node [0-9]*,//' | cut -c1-70 | sort | uniq -c | sort -rn | head
