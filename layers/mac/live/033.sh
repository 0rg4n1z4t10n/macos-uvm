# MacPorts, and the editors' command lines.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare macports zed vscode || exit 1
round ports basics macports zed vscode
summary
