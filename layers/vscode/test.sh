#!/bin/bash
# The command line runs VS Code's own Node.js; the editor itself needs a window.
. "$(dirname "$0")/../tools/lib.sh"
export HOME=$work ELECTRON_RUN_AS_NODE=1
command -v code-app > /dev/null || { echo "SKIP: only in the VM"; exit 0; }
cli=/Volumes/vscode/VisualStudioCode.app/Contents/Resources/app/out/cli.js
same node 42 code-app -p '6*7'
check version code-app "$cli" --version
check extensions code-app "$cli" --user-data-dir "$work/d" --extensions-dir "$work/e" --list-extensions
[ "${NET:-1}" = 1 ] && LIMIT=180 check install-extension code-app "$cli" --user-data-dir "$work/d" --extensions-dir "$work/e" --install-extension editorconfig.editorconfig
finish
