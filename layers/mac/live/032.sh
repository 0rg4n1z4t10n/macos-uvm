# The Node recipe with the published tool.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
curl -fsSL -o uvm.pkg "https://github.com/$GITHUB_REPOSITORY/releases/download/v0.0.5/macos-uvm-0.0.5.pkg" && sudo installer -pkg uvm.pkg -target / > /dev/null
uvm=$(command -v uvm || echo /usr/local/bin/uvm)
"$L/tools/fetch.sh" node x86_64
limit 900 "$uvm" build -t layer-node:test "$L/node" > log/uvm-build.log 2>&1; echo "uvm build: status $?"; tail -15 log/uvm-build.log
limit 200 "$uvm" run --rm layer-node:test -- /bin/bash -c 'node --version && npm --version' > log/uvm-run.log 2>&1; echo "uvm run: status $?"; tail -5 log/uvm-run.log
