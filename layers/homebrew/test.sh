#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1
[ "$(uname)" = Linux ] && PATH=/home/linuxbrew/.linuxbrew/bin:$PATH
[ "$(uname)" = Darwin ] && { check setup homebrew-setup; export PATH=/usr/local/bin:/opt/homebrew/bin:$PATH; }
check version brew --version
check config brew config
LIMIT=300
check install-relocatable brew install jq
same jq 2 "$(brew --prefix)/bin/jq" -n 1+1
check install-with-libraries brew install wget
check wget "$(brew --prefix)/bin/wget" -q -O /dev/null https://example.com
check list brew list --versions
check uninstall brew uninstall jq
finish
