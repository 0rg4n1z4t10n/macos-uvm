#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
"$VMM/ci/vmsh.py" -t 20 'ls -la /usr/local/uvm; perl /usr/local/uvm/tcpd.pl & sleep 3; kill %1; ls /usr/lib/perl5 /System/Library/Perl 2>&1 | head; find / -name "Socket.*" -not -path "/uvm/*" 2>/dev/null | head'
