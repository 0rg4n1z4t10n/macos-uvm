#now
cd "$OUT"; awk '$1>405 && $1<444' vm/serial.log | grep -v "SandboxHelper\|trim'ing" | cut -c1-420 | head -70; grep -a -c "code signature validation" vm/serial.log; echo; tail -5 vm/serial.log | cut -c1-200
codesign -dvvv "/Library/Developer/CoreSimulator/Volumes/iOS_22F77/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 18.5.simruntime/Contents/Resources/RuntimeRoot/sbin/launchd_sim" 2>&1 | head -20
