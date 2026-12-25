# uv and Go with curl's certificates, npm without LaunchServices.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare python node go git || exit 1
round fetches git basics python node go
summary
