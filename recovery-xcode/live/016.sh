#now
cd "$OUT"; ls -la test.log opens.txt; tail -5 test.log | cut -c1-300; wc -l opens.txt; ps axo pid,etime,%cpu,stat,command -r | grep -v "ps axo" | head -14 | cut -c1-170; uptime
