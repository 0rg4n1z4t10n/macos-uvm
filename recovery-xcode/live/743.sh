#now
# Beside 736's iPhone start: the Mac's memory and processors after 3 and 5 minutes.
for s in 180 120; do sleep $s; sysctl -n vm.swapusage; vm_stat | grep -E "Pages free|File-backed|occupied by comp|outs"; top -l 2 -n 5 -s 5 -o cpu -stats command,cpu,mem,cmprs,state | tail -14 | grep -vE "^$|Networks|SharedLibs|MemReg"; done
