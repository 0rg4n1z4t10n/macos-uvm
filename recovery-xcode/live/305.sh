cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$g -t 10 '(WAIT=1200 bash /usr/local/uvm/simboot.sh > /tmp/simboot.txt 2>&1 < /dev/null; echo "simboot: rc 0" >> /tmp/simboot.txt) & echo started'
$T/watch.sh /tmp/simboot.txt 20 /tmp/bs.txt; $g -t 60 -o log/shot305.png 'cat /uvm/tmp/shot.png'
$g -t 10 '(bash /usr/local/uvm/app.sh test > /tmp/test.txt 2>&1 < /dev/null &) ; echo started'
$T/watch.sh /tmp/test.txt 25
