# What a program gets that reads a file all the time while the host changes it in place, and while the host replaces it.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-m > /dev/null 2>&1; none_runs; h=share/t; begin n
export VMM_K=n
watch() { # TITLE COMMAND
  echo 0 > $h/r; guest $k "cat $T/r" > /dev/null; echo "=== $1"
  (sleep 1; for i in $(seq 60); do eval "$2"; sleep 0.05; done; touch $h/end) &
  guest $k "while ! [ -e $T/end ]; do cat $T/r 2>&1; done" > read.txt; wait; rm -f $h/end
  tr '\0' '0' < read.txt | sed 's/^[0-9][0-9]*$/good/; s,/private/tmp/s/t/,,' | sort | uniq -c | sort -rn | head -6; echo "different: $(grep -a '^[0-9][0-9]*$' read.txt | sort -u | wc -l)"
}
watch "changed in place" 'echo $((i + 100)) > $h/r'
watch "changed in place, longer and shorter" 'echo $((i % 2 ? i : i + 10000)) > $h/r'
watch "replaced" 'echo $((i + 100)) > $h/r.new; mv $h/r.new $h/r'
watch "nothing changes" 'true'
