# Finished layers in a new VM with Apple's certificate services: what fails without them may work with them.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare && services runner accounts || exit 1
SVC="trustd and securityd" round again git basics node python go java svc
summary
