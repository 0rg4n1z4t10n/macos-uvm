#now
# Unstick 001 and 004 (vmsh waited on a VM that never started: oc.cdr was not made).
pkill -f 'cmd-1.sh|cmd-4.sh'; pkill -f vmsh.py; sleep 2; pkill -9 -f vmsh.py; ps -axo pid,command | grep -E "cmd-|vmsh" | grep -v grep; true
