# Which programs an Intel Mac's kernel holds to the hashes of the pages they run (CS_ENFORCEMENT, 0x1000): asked on the host, no VM. A Developer ID program with the hardened runtime, and all that run here.
W=$GITHUB_WORKSPACE; make -C "$W/vmm/guest" build/signed > /dev/null; S=$W/vmm/guest/build/signed; sw_vers -productVersion; uname -m
n=$(ls -d ~/actions-runner/cached/externals/node2*/bin/node ~/actions-runner/externals/node2*/bin/node 2> /dev/null | tail -1); codesign -dv "$n" 2>&1 | grep -E "flags|Team"
"$n" -e 'setTimeout(() => {}, 8000)' & sleep 2; $S -p $!; ps -p $! -o pid,command
for a in "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" /Applications/Xcode.app/Contents/MacOS/Xcode /usr/local/bin/pwsh /usr/local/bin/dotnet; do [ -e "$a" ] && codesign -dv "$a" 2>&1 | grep -oE "flags=[^ ]*" | sed "s|^|$a |"; done
echo "all with enforcement:"; sudo $S -p | sort -k2 -u | head -40; echo "of $(ps ax | wc -l) processes"; sysctl vm.cs_process_enforcement vm.cs_system_enforcement
