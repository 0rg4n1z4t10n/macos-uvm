# The uvm tool's release build for both processors: one after the other, as scripts/package.sh does it, and side by side; and the build of its tests.
git clone -q --depth 1 -b claude/project-thread-nnsngh "https://github.com/$GITHUB_REPOSITORY" uvm; cd uvm || exit 1
git log -1 --format=%h; sysctl -n hw.ncpu hw.memsize; swift --version 2>&1 | tail -1
took() { local t=$SECONDS; "$@" > "../swift.log" 2>&1 || tail -20 ../swift.log; echo "TOOK $((SECONDS - t)) s: $*"; }
arch() { swift build -c release --arch "$1" --scratch-path "$2" --product uvm && swift build -c release --arch "$1" --scratch-path "$2" --product uvm-agent; }
both() { arch arm64 "$1" > ../a.log 2>&1 & arch x86_64 "$2" > ../b.log 2>&1; local x=$?; wait $! && [ $x = 0 ] || { tail -20 ../a.log ../b.log; return 1; }; }
took swift package resolve
took arch arm64 .build; took arch x86_64 .build
rm -rf .build; took swift package resolve; cp -R .build .build-arm64; took both .build-arm64 .build
took swift build --build-tests; took swift test --skip-build
