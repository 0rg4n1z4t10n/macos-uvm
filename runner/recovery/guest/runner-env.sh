# Sourced by run-job.sh: the environment the runner gets in a Recovery VM.
# Recovery has no user accounts to speak of, so the runner runs as root, with
# its home, temporary files and work folder on the layer disk.
L=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export PATH="$L/tools/bin:$L/git/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export GIT_EXEC_PATH="$L/git/libexec/git-core" GIT_TEMPLATE_DIR="$L/git/share/git-core/templates"
export HOME="$L/home" TMPDIR="$L/tmp/" RUNNER_ALLOW_RUNASROOT=1 LANG=en_US.UTF-8
mkdir -p "$HOME" "$TMPDIR"
for t in /Volumes/*/uvm-tool-cache; do [ -d "$t" ] && export RUNNER_TOOL_CACHE=$t AGENT_TOOLSDIRECTORY=$t; done
