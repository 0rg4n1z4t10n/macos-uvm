cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
echo "== VM"; $g -t 100 "$(cat $R/guest/bench.sh)"; echo "== host, VM idle"; bash $R/guest/bench.sh
