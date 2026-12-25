# Java and CMake, then all of this session read-only.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare && services runner accounts || exit 1
round java basics cc java cmake
SVC="trustd and securityd"; round again ruby cocoapods fastlane java cmake basics svc
summary
