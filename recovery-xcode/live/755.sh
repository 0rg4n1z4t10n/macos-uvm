#now
# Who copies and clears so much memory: the stacks of 752's profile. 753 ends here, the profile goes first.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
pkill -f cmd-753.sh; down
. ./kdkroot.txt; python3 "$VMM/tools/kprof.py" prof --kdk "$KDKROOT" --from 181 --to 361 --folded folded.txt > /dev/null 2>&1; ls -l folded.txt
for f in memmove __bzero '\[user\]' legacy_write; do echo "== $f"; awk -v f="$f" '{n=$NF; $NF=""; k=split($0,a,";"); if (a[k] ~ f) {t+=n; s=""; for (i=k;i>0&&i>k-9;i--) s=s a[i] "<"; c[s]+=n}} END {for (s in c) printf "%d %s\n", c[s]/1000, s; }' folded.txt | sort -rn | head -7 | cut -c1-330; done
