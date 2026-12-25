# With Apple's certificate services as a layer: Go's https needs them.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare && services runner accounts || exit 1
[ -s go.img ] || round go basics go
SVC="trustd and securityd" round again git basics python go svc
summary
