# MacPorts with a compressor it can find, Zed as root, VS Code; then VS Code's signature check with Apple's certificate services.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare macports vscode zed || exit 1
round ports basics macports vscode zed
serve code keychain basics vscode && { test_layer vscode "with keychain"; stop; }
summary
