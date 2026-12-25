#now
# Beside script 708: is the VM's audio service up now, or does it hang where it crashed before?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"; VM=layervm
g -t 20 'ps axo pid,etime,time,command | grep -iE "[a]udio" | cut -c1-160; launchctl print system/com.apple.audio.coreaudiod | grep -E "state|runs|last exit|pid"; tail -2 /tmp/bs.txt'
g -t 150 'export PATH=$PATH:/uvm/Xcode.app/Contents/Developer/usr/bin; p=$(pgrep -x coreaudiod | head -1); lldb --batch -p $p -o "bt all" -o detach 2>&1 | grep -E "thread #|frame #" | sed -E "s/0x[0-9a-f]+ //" | cut -c1-160 | head -80'
