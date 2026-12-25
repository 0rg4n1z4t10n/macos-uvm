# MacPorts in a real /opt/local.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; rm -f macports.img; prepare macports || exit 1
round ports basics macports
summary
