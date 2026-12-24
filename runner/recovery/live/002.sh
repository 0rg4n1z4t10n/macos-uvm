#now
# 002: 001 hangs in hdiutil create -srcfolder; stop that hdiutil so the session goes on.
ps -axo pid,etime,command | grep -E "hdiutil|diskimages" | grep -v grep | cut -c1-160
sudo pkill -f "hdiutil create" && echo "stopped hdiutil create"
sleep 5; ps -axo pid,etime,command | grep -E "hdiutil" | grep -v grep | cut -c1-160
