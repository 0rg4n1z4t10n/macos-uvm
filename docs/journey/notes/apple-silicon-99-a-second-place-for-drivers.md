# A second place for drivers (1 January 2027)

macOS 11.0 to 11.3 lacks the graphics driver for a VM's card, and 11.4's works there. In Recovery the disk is ours, so the driver's file goes next to Apple's own. All of macOS 11 is another matter: its system volume carries Apple's seal, and one more file in it breaks the seal.

So where else does a program look for a card's driver? Read on Linux, out of Apple's own images, without starting anything:

1. Metal's library names no folder at all, only the message "Failed to find bundle for accelerator bundle named".
2. The sandbox rules of the window server and of the shader compiler let them read two places: `/System/Library/Extensions` and `/Library/GPUBundles`.
3. The one library that names both is `libsystem_sandbox`. Next to them stand `com.apple.rootless` and `KernelExtensionManagement`.
4. `rootless.conf` has the line that belongs to it: `/Library/GPUBundles` is protected, and only `KernelExtensionManagement` may write there.

`/Library` lies on the Data volume, outside the seal. So the driver goes there, marked as protected the way Apple marks it, and Apple's system volume stays as it is.

What is inferred: that the mark is what makes macOS trust the folder. Nothing has been started with it yet.
