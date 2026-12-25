# Runners release: draft notes

## The base starts none of Apple's services

The base that each Intel Mac makes for the direct boot now holds none of Apple's launchd jobs in its list, only uvm's own (the
agent, the network and the name service), and keeps Apple's job files aside in `System/Library/LaunchDaemons.uvm-disabled`.
An image names the services it needs in `services:` (`runner`, `network`, `code-signing`, ...), and `services: [all]` gives
every job of recovery's list, as the base had before. For existing images this changes one thing: the switch to Apple's
launchd (`kill -USR1 1` or `uvm.launchd=1`) no longer starts Apple's jobs unless the image names them, so an image that relied
on them, such as one that ran `hdiutil` or `codesign -v` after the switch, adds `services: [disk-images]`, `services:
[code-signing]` or `services: [all]` to its uvm.yaml. Every Mac makes its base again on the first build or start after the
update.

## uvm-runner's config folder is a live read-only share

uvm-runner hands each VM its one-time runner config with `uvm run -v HOST_DIR:uvm-runner:ro`. With the shared folders
release this is a virtio-fs share at `/Volumes/uvm-runner`, as every `-v HOST_DIR:TAG:ro` on the recovery base, instead of a
disk image made from the folder at each start: nothing is copied before the VM starts, and the VM gets one disk fewer. A
runner image built before shared folders gets its base made again once, at its first job, which needs `sudo` on that Mac;
building the image again with this release avoids that.
