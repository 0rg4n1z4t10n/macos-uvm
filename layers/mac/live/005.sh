# Playwright's browsers without a window.
. "$GITHUB_WORKSPACE/layers/mac/lib.sh"
make_layer playwright 1536 && tests web playwright node basics
