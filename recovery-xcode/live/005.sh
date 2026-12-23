#now
cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools
clang -arch x86_64 -mmacosx-version-min=11.0 -Os -o "$OUT/uvm-agent" "$COMPAT/agent/uvm-agent.c" && codesign -f -s - "$OUT/uvm-agent"
while [ ! -s BaseSystem.cdr ] || pgrep -f "hdiutil convert" > /dev/null; do sleep 2; done
export AGENT=$OUT/uvm-agent
bash -x $T/mkroot.sh "$OUT/BaseSystem.cdr" "$OUT/root-plain.raw" 2>&1 | tail -80
grep -v "^off" root-plain.raw.jobs.txt | cut -c1-150
