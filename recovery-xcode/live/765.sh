#now
# What the home screen waits for now.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
g -t 20 'tail -3 /tmp/bs.txt; tail -3 /tmp/profile.txt | cut -c1-150'
u -t 100 "/tmp/stacks.sh SpringBoard backboardd appprotectiond lsd" > log/stacks765.txt 2>&1; wc -l log/stacks765.txt
