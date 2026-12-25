# Session 3. Playwright's browsers without a window, with empty stand-ins for the frameworks that recovery lacks.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
"$L/tools/fetch.sh" playwright x86_64 > log/fetch-playwright.log && "$L/tools/fetch.sh" cc x86_64 > /dev/null && mkdir -p zig && unzip -qo "$L"/cc/files/ziglang-*.whl -d zig && chmod 755 zig/ziglang/zig || exit 1
"$L/playwright/stubs.sh" "$PWD/zig/ziglang/zig" --have "$L/base/24H241-seen.txt" || exit 1
READY=playwright round web basics node playwright
summary
