cd vm; ls -la . rec; tr '\r' '\n' < fetch.txt | grep -v downloaded | cat -v | tail -20; head -c 300 vm-up.out
