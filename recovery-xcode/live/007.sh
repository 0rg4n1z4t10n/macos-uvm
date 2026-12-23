#now
ls -la $OUT; ps axo pid,ppid,etime,%cpu,stat,command | grep -vE "ps axo|/System/|/usr/libexec/" | tail -60 | cut -c1-200; top -l 2 -n 8 -o cpu -s 3 | tail -10; iostat -w 2 -c 3
