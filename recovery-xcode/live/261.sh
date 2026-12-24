cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$g -t 30 'cd /uvm/work/dd/Build/Products/Release-iphoneos; ls -la Probe.app; file Probe.app/Probe 2>/dev/null; find Probe.app -name "*.storyboardc" -o -name "Assets.car"; lipo -archs Probe.app/Probe 2>/dev/null; /uvm/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/lipo -archs Probe.app/Probe'
$g -t 10 '(bash /uvm/app.sh sim > /tmp/sim.txt 2>&1 < /dev/null &) ; echo started'
