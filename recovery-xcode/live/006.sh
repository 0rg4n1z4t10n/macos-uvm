#now
sudo pkill -x du; sleep 20; ls -la $OUT; df -h /System/Volumes/Data | tail -1; ps axo pid,etime,%cpu,command -r | head -15
