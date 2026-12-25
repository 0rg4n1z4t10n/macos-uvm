# others.py against macOS's own figures, a minute long, and what else keeps this Mac's processors busy.
W=$GITHUB_WORKSPACE; o() { sudo -n python3 "$W/vmm/hosts/others.py" "$1"; }
cat log/ready.txt | tail -1; time o a.json; ps -axo pid,ppid,etime,time,command | grep -E "[A]nka/|[d]iskarbitrationd|[p]rovjobd|[h]osted-compute|[s]toragekitd" | cut -c1-150
for i in 1 2 3 4; do sudo -n true; top -l 2 -s 14 -n 12 -o cpu -stats pid,command,cpu,time | tail -12; o a.json; done
python3 -c "while True: pass" & p=$!; sleep 5; python3 - "$W" $p <<'P'
import sys; sys.path.insert(0, sys.argv[1] + "/vmm/hosts"); import others
print("a busy loop of 5 s reads as %.1f s" % others.usage()(int(sys.argv[2])))
P
kill $p; bash -c 'python3 -c "import time; t = time.time()
while time.time() - t < 3: pass"; sleep 2' & p=$!; sleep 4.5; python3 - "$W" $p <<'P'
import sys; sys.path.insert(0, sys.argv[1] + "/vmm/hosts"); import others
print("an ended child of 3 s reads as %.1f s" % others.usage()(int(sys.argv[2])))
P
