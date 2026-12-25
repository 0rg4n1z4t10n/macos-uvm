#now
# Keeps what 040 built, before it is removed at its end, for 044.
cd "$GITHUB_WORKSPACE/out"; rm -rf kept; mkdir kept; cp -c uvm-src/.build/debug/uvm kept/ && cp -cR uvm-src/.build/debug/*.bundle kept/ 2>/dev/null; cp -cR uvm-home kept/uvm-home; cp -cR uvm-src/vmm kept/vmm; ls kept; du -sh kept/vmm kept/uvm-home; UVM_HOME=$PWD/kept/uvm-home kept/uvm images
