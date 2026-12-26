#!/bin/bash
# images-one.sh EXAMPLE SKIP_NET: builds, tests and privately pushes one runner image from the installed PKG.
# Its log goes to vmm-logs/<run>-images-EXAMPLE every minute and once more at the end.
e=$1
log=$GITHUB_WORKSPACE/images-$e.txt
logs=$RUNNER_TEMP/logs
save() {
	( umask 077; mkdir -p "$logs"; cd "$logs" || exit
	  [ -d .git ] || git init -q
	  cp "$GITHUB_WORKSPACE"/images-*.txt . 2> /dev/null || exit 0
	  git add -A && git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "logs at $(date -u +%T)" > /dev/null 2>&1 &&
	    git push -qf "https://x-access-token:$GITHUB_TOKEN@github.com/$GITHUB_REPOSITORY" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-images-$e" > /dev/null 2>&1 )
}
( while sleep 60; do save; done ) &
saver=$!
echo "== $e $(date -u +%T)" | tee "$log"
EXAMPLES=/usr/local/share/macos-uvm/examples EXAMPLE=$e SKIP_NET=$2 PUSH=1 FILE_LIST=$GITHUB_WORKSPACE/files-$e.txt \
	REF=ghcr.io/$GITHUB_REPOSITORY_OWNER/uvm-test-$e:ci-$GITHUB_RUN_ID \
	scripts/test-runner-image.sh 2>&1 | tee -a "$log"
code=${PIPESTATUS[0]}
echo "== $e done $(date -u +%T), exit $code" | tee -a "$log"
kill "$saver" 2> /dev/null
save
exit "$code"
