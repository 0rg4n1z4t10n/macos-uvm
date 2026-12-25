# Playwright's browsers without a window, on empty stand-ins for the frameworks that recovery lacks.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare node playwright || exit 1
round web basics node playwright
summary
