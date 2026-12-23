#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; $GITHUB_WORKSPACE/recovery-xcode/tools/mkxcode.sh "$PWD/xcode.dmg" 14g; du -m xcode.dmg
