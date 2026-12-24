#now
find /System/Library/Frameworks/AudioToolbox.framework /System/Library/Frameworks/CoreAudio.framework /System/Library/PrivateFrameworks/*udio* /System/Library/Frameworks/AVFAudio.framework -name "*.xpc" 2>/dev/null
cd "$OUT"; $GITHUB_WORKSPACE/recovery-xcode/tools/withroot.sh "$PWD/BaseSystem.cdr" bash -c 'cd /tmp/uvm-root; find System/Library/Frameworks/AudioToolbox.framework System/Library/Frameworks/CoreAudio.framework System/Library/PrivateFrameworks/*udio* -name "*.xpc"; ls -la System/Library/Sandbox/Profiles | grep -c .; ls System/Library/OpenDirectory System/Library/Sandbox/Profiles | grep -i opendir'
ls /System/Library/Sandbox/Profiles | grep -i opendir; ls /System/Library/OpenDirectory
