cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools; rm -f log/shot*.png
$T/get.sh /uvm/tmp/shot.png log/shot2.png; cp vm/serial.log log/serial.txt
