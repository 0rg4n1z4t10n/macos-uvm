#now
# On the Mac itself: does altool start, and where are the files that it and xctrace miss in the VM?
x=$(readlink -f /Applications/Xcode.app); xcrun altool --version 2>&1 | tail -3; find "$x/Contents" -name Defaults.properties 2> /dev/null | head; find "$x/Contents" /Library/Developer /usr/bin -name "devicectl" 2> /dev/null; find "$x/Contents" -maxdepth 6 -name "XCTraceCore.framework" 2> /dev/null; du -sh "$x"/Contents/Applications/*
