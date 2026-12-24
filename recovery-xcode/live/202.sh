cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; T=$GITHUB_WORKSPACE/recovery-xcode/tools
C=/System/Volumes/Data/Library/Developer/CoreSimulator/Caches
export NORUNTIME=1 MEM=6144 SETUP="/usr/local/uvm/setup.sh -n /Applications/Xcode_16.4.app /Library/Developer/CoreSimulator/Volumes/iOS_22F77 $C"; $T/boot.sh
ifconfig bridge100 | grep inet
vmsh -t 30 'ifconfig en0 | grep -E "ether|inet "; ls -la /uvm/simcaches/dyld/*; time head -c 200000000 /uvm/simcaches/dyld/24H241/com.apple.CoreSimulator.SimRuntime.iOS-18-5.22F77/dyld_sim_shared_cache_x86_64 | wc -c'
vmsh -t 240 'WAIT=90 /usr/local/uvm/simboot.sh'
