# Session 4. Browsers without a window, on empty stand-ins for the frameworks that recovery lacks: Playwright's own, then Firefox and Chrome.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare node playwright macports firefox chrome zed vscode || exit 1
round web basics node playwright macports
round apps basics firefox chrome zed vscode
summary
