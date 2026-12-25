#now
# In 780's VM, whose iPhone has settled: does the start finish, then both tests; at the end the iPhone is shut down and its disk kept.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
for i in $(seq 12); do g -t 20 'grep -q Finished /tmp/bs2.txt' && break; sleep 10; done; g -t 20 'grep -v "^ *$" /tmp/bs2.txt | tail -2'
u -t 100 '/tmp/stacks.sh CoreSimulatorBridge > /uvm/tmp/st.txt 2>&1; grep -v "libdispatch\|libsystem\|dyld" /uvm/tmp/st.txt | head -40'
for t in test uitest; do u -t 700 "/tmp/app.sh $t" 2>&1 | grep -v "system.log: Perm"; ctl get "/uvm/work/$t.log" "log/$t-788.log"; done
