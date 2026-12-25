# The compiler and what needs it.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
ALSO="go cmake" round two basics cc rust ruby git go cmake
summary
