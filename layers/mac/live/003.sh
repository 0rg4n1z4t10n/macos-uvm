# The same layers read-only in a new VM, with Apple's certificate services, then Rust.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare && services runner accounts || exit 1
SVC="trustd and securityd"; round again git basics node python cc go svc; SVC=
round rust cc basics rust
summary
