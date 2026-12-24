# The rest of 001: its boot failed on a missing folder.
sudo mdutil -a -i off > /dev/null 2>&1
cd "$OUT"; . ./kdkroot.txt; K="$GITHUB_WORKSPACE/vmm/kernel"
"$GITHUB_WORKSPACE/vmm/ci/trial.sh" first REBUILD=1 PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'kmutil showloaded 2>/dev/null | sed -E "s/ +/ /g" | cut -d" " -f7- ' > log/loaded.txt; wc -l log/loaded.txt
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'sw_vers; ls /System/Library/Extensions | wc -l; ls /System/Library/Extensions/apfs.kext/Contents/MacOS 2>&1'
"$GITHUB_WORKSPACE/vmm/ci/vmsh.py" -t 60 'ls -lO /System/Library/dyld /bin/bash /usr/lib/dyld; df -h /'
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
mkdir -p kc; "$K/kc.sh" get vm/uvmrec.cdr kc/apple.kc
python3 "$K/kcinfo.py" kc/apple.kc --kdk "$KDKROOT" --names > log/apple-kc.txt; head -20 log/apple-kc.txt; tail -1 log/apple-kc.txt
python3 "$K/kcset.py" "$KDKROOT" "$K/sets/minimal.txt" --out kc/minimal.txt
