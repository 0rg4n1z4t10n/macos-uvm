# m1n1, built unchanged

Two builds of [m1n1](https://github.com/AsahiLinux/m1n1), Asahi Linux' boot loader for Apple silicon, for tests of macos-uvm. This branch holds nothing else and is never merged.
m1n1 is the work of the Asahi Linux contributors, who have nothing to do with these builds.

| File | Asahi's source | SHA-256 |
|---|---|---|
| v2.0.1/m1n1-v2.0.1.bin | [5e3a756398bfe50189a1018ff2b876d61d395c08](https://github.com/AsahiLinux/m1n1/tree/5e3a756398bfe50189a1018ff2b876d61d395c08) | 837291b14627502b973c95eb49dce5e76d61f11d2ff6f1707573219e4aa9c931 |
| v1.9.9/m1n1-v1.9.9.bin | [809541515659bf4e504807fd72bc0a539be5eee7](https://github.com/AsahiLinux/m1n1/tree/809541515659bf4e504807fd72bc0a539be5eee7) | b5968efd5e5fad5d6e0454072fc0addfced73b78c660eea286d08cf38cdf95ee |

**Built** on GitHub's Ubuntu runner by [this run](https://github.com/0rg4n1z4t10n/macos-uvm/actions/runs/52458612472), without any change to the source: `git clone --recurse-submodules` of the tag,
then `make`, with gcc-aarch64-linux-gnu and Rust's target aarch64-unknown-none-softfloat (`compat/arm64/m1n1/build.sh` on the branch claude/project-thread-yqp5jv). The file is `build/m1n1.bin`.

**Licences:** from 2.0.0 on m1n1 is under the GNU GPL, version 2 or later; earlier versions are under the MIT licence, some of their files under the GPL. Each folder has the licences that came with its version, and the whole
source of that version with its submodules, so that you can build the same file yourself. The Apache licence of macos-uvm doesn't apply to this branch.
