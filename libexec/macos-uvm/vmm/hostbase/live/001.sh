# What this Mac's system holds (no VM), and how long the lists and the disk map take to make.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
build || exit 1
perl -e 'alarm shift; exec @ARGV' 420 "$H/ci/facts.sh" > log/facts.txt 2>&1; grep -E '^==|virtio|readable|root only' log/facts.txt | cut -c1-300
for kind in small full; do
  "$H/base-spec.sh" $kind > spec-$kind
  ( time "$H/build/hostfs" map spec-$kind $kind.map ) 2>&1 | grep -v '^$\|user\|sys'; ls -l $kind.map
done
