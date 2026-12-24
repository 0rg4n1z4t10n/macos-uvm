# What fills the quiet stretches of the kernel's log: the profile between two lines, for the slowest pairs.
cd "$OUT"; . ./kdkroot.txt
for r in x2dl-prof:x2dl; do
  log=log/serial-${r%:*}.log prof=prof/${r#*:}.prof
  awk '$1 ~ /^[0-9.]+$/ {d=$1-p; if (p && k && d>0.25) print p, $1, substr(l,1,60); if (/Darwin Kernel Version/) k=1; p=$1; l=$0} /UVM-SHELL ready/ {exit}' "$log" > gaps.txt
  while read -r a b what; do
    echo "#### $a to $b s, after: $what"
    python3 "$GITHUB_WORKSPACE/vmm/tools/kprof.py" "$prof" --kdk "$KDKROOT" --t0 @prof/x2dl.t0 --from "$a" --to "$b" --top 14 --no-timeline --folded f.txt 2>&1; echo "-- stacks"; awk "{print \$NF, \$0}" f.txt | sort -rn | head -14 | cut -c1-420 
  done < gaps.txt
done > log/gaps.txt 2>&1
wc log/gaps.txt; cat gaps.txt
