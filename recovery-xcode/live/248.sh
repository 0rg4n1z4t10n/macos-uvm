cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$g -i $R/guest/app.sh 'cat > /uvm/app.sh'
$g -t 290 'bash /uvm/app.sh device; uptime'
