# Java's text again: the function that measures glyphs returns something, so its arguments had shifted.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; rm -f java.img fetched-java; prepare java || exit 1
round java basics java
summary
