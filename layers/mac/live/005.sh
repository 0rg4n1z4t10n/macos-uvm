# Playwright's browsers without a window, with empty stand-ins for the frameworks that the list from script 1 lacks.
. "$GITHUB_WORKSPACE/layers/mac/lib.sh"
"$L/tools/fetch.sh" playwright x86_64 && "$L/tools/fetch.sh" cc x86_64 && mkdir -p zig && unzip -qo "$L"/cc/files/ziglang-*.whl -d zig && chmod 755 zig/ziglang/zig || exit 1
"$L/playwright/stubs.sh" "$PWD/zig/ziglang/zig" --have log/libraries.txt || exit 1
READY=1 make_layer playwright 1536 && tests web playwright node basics
