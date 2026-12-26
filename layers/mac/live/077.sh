# 6 to 9: the Node recipe with the newest published uvm, as a user would.
#starts 4
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
u=$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq '.assets[].browser_download_url' 2> /dev/null | grep pkg || curl -fsSL "https://api.github.com/repos/$GITHUB_REPOSITORY/releases/latest" | sed -n 's/.*"browser_download_url": "\(.*pkg\)".*/\1/p' | head -1)
echo "$u"; curl -fsSL -o uvm.pkg "$u" && sudo installer -pkg uvm.pkg -target / > /dev/null || exit 1
uvm=$(command -v uvm || echo /usr/local/bin/uvm); "$uvm" --version
"$L/tools/prepare.sh" node x86_64
t=$SECONDS; limit 900 "$uvm" build -t layer-node:test "$L/node" > log/uvm-build.log 2>&1; echo "uvm build: status $? after $((SECONDS - t)) s"; tail -25 log/uvm-build.log
limit 200 "$uvm" run --rm layer-node:test -- /bin/bash -c '. /Volumes/node/env.sh; node -p "6*7"; npm --version' > log/uvm-run.log 2>&1; echo "uvm run: status $?"; tail -5 log/uvm-run.log
"$uvm" ps; pkill -f uvm-vmm-core && echo "a VM was left running"; true
