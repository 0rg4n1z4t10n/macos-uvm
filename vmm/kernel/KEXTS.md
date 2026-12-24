# The drivers left out of Apple's kernel collection

`UVM_VMM_KEXTS=FILE` starts Apple's collection with only the drivers that FILE names (and the kernel with its interfaces). Of the 211 drivers
in recovery's collection, macOS loads 79 in our VM; the other 132 cost time only. The file on disk doesn't change: the VMM leaves them out
while it loads the collection into the VM's memory, so the next start can take another list.

| Group left out | Drivers | KB | What stops working without it |
|---|---|---|---|
| Wi-Fi | 10 | 6,468 | Wi-Fi cards. Our VMs have a virtual network card |
| Thunderbolt | 8 | 2,964 | Thunderbolt devices |
| Ethernet | 11 | 2,456 | Real and USB network cards, and VMware's. Our card is virtio-net |
| USB controllers and hubs | 18 | 1,456 | Every USB device, so also the keyboard and tablet of a window. **Goes back for VMs with a window** |
| Parts of real Macs | 22 | 1,148 | Battery, embedded controller, Intel's I2C and SPI, NVIDIA's chipset. Nothing in a VM |
| Other disk controllers | 12 | 876 | Disks on NVMe, old ATA, RAID cards. Ours are virtio-blk and AHCI |
| CoreStorage | 2 | 820 | Disks in Apple's older volume manager (Fusion drives, FileVault before macOS 10.13) |
| CD, DVD, Blu-ray and card readers | 18 | 684 | Installing from an ISO on an AHCI CD drive. Our own images don't need one |
| Keyboard, mouse, trackpad, game controllers | 14 | 612 | Typing and clicking in a VM with a window. **Goes back for VMs with a window** |
| Bluetooth | 10 | 576 | Bluetooth adapters. The family itself stays, since recovery loads it |
| Disk images | 7 | 224 | `hdiutil` with the older kernel driver, for instance `ram://` disks. **Goes back into the product's list**: jobs open and make images. Not proven either way: `hdiutil` says "Device not configured" with every list, since the services it asks don't run without `launchd` (`505.log`) |

macOS can't fetch a left-out driver later: with this collection it's missing until the VM starts again. So an image has to say what it needs,
and three lists cover the cases known so far:

| List | Drivers | For |
|---|---|---|
| `sets/loaded.txt` | 79 | Measuring: exactly what recovery loads |
| `sets/product.txt` | 86 | Runners and commands: the same plus disk images. One start, worked |
| `sets/window.txt` | 118 | A VM with a window: the same plus USB, keyboard and mouse. Not started yet |

Without `UVM_VMM_KEXTS` nothing is left out, which is also the way back when something is missing.

## Every driver left out

**Bluetooth**: `com.apple.driver.AppleBluetoothDebug`, `com.apple.driver.AppleBluetoothDebugService`, `com.apple.driver.AppleBluetoothModule`, `com.apple.driver.AppleBluetoothMultitouch`, `com.apple.driver.AppleConvergedIPCOLYBTControl`, `com.apple.driver.AppleHIDALSService`, `com.apple.driver.AppleBluetoothHIDKeyboard`, `com.apple.driver.AppleBluetoothHIDMouse`, `com.apple.driver.AppleHSBluetoothDriver`, `com.apple.driver.IOBluetoothHIDDriver`

**CD, DVD, Blu-ray and card readers**: `com.apple.driver.AppleSDXC`, `com.apple.driver.AppleHollywood`, `com.apple.driver.AppleMemorexCDROMDriver`, `com.apple.driver.AppleUSBCardReader`, `com.apple.driver.AppleUSBMassStorageInterfaceNub`, `com.apple.driver.AppleUSBODD`, `com.apple.driver.MKE_LF_D211A`, `com.apple.driver.MKE_SR_8171`, `com.apple.driver.PioneerSuperDrive`, `com.apple.driver.PlasmonUDO`, `com.apple.driver.WriteProtectedMediaDriver`, `com.apple.iokit.IOBDStorageFamily`, `com.apple.iokit.IOCDStorageFamily`, `com.apple.iokit.IODVDStorageFamily`, `com.apple.iokit.IOSCSIMultimediaCommandsDevice`, `com.apple.iokit.IOSCSIReducedBlockCommandsDevice`, `com.apple.iokit.SCSITaskUserClient`, `com.apple.driver.iPodSBCDriver`

**CoreStorage**: `com.apple.driver.CoreStorage`, `com.apple.driver.CoreStorageFsck`

**Disk images**: `com.apple.driver.DiskImages.FileBackingStore`, `com.apple.driver.DiskImages.HTTPBackingStore`, `com.apple.driver.DiskImages.KernelBacked`, `com.apple.driver.DiskImages.RAMBackingStore`, `com.apple.driver.DiskImages.ReadWriteDiskImage`, `com.apple.driver.DiskImages.SparseDiskImage`, `com.apple.driver.DiskImages.UDIFDiskImage`

**Ethernet**: `com.apple.driver.usb.cdc`, `com.apple.driver.usb.cdc.ecm`, `com.apple.driver.usb.ethernet.asix`, `com.apple.driver.usb.cdc.ncm`, `com.apple.driver.usb.networking`, `com.apple.driver.usb.realtek8153patcher`, `com.apple.iokit.AppleBCM5701Ethernet`, `com.apple.driver.AppleEthernetAquantiaAqtion`, `com.apple.AppleEthernetAquantiaAqtionFirmware`, `com.apple.driver.AppleVmxnet3Ethernet`, `com.apple.iokit.IOEthernetAVBController`

**Keyboard, mouse, trackpad, game controllers**: `com.apple.driver.AppleActuatorDriver`, `com.apple.driver.AppleGameControllerPersonality`, `com.apple.driver.AppleHIDKeyboard`, `com.apple.driver.AppleHIDMouse`, `com.apple.driver.AppleUSBHIDMouse`, `com.apple.driver.AppleIRController`, `com.apple.driver.AppleInputDeviceSupport`, `com.apple.driver.AppleMultitouchDriver`, `com.apple.driver.AppleTopCaseHIDEventDriver`, `com.apple.driver.AppleUSBTopCaseDriver`, `com.apple.iokit.IOGameControllerFamily`, `com.apple.iokit.IOUSBHIDDriver`, `com.apple.iokit.IOUSBHIDDriverPM`, `com.apple.driver.usb.IOUSBHostHIDDevice`

**Other disk controllers**: `com.apple.driver.AppleEffaceableNOR`, `com.apple.driver.AppleEffaceableTDM`, `com.apple.driver.AppleLSIFusionMPT`, `com.apple.driver.AppleRAID`, `com.Areca.ArcMSR`, `com.apple.iokit.IOAHCISerialATAPI`, `com.apple.iokit.IOATAFamily`, `com.apple.iokit.IOATABlockStorage`, `com.apple.iokit.IOATAPIProtocolTransport`, `com.apple.iokit.IONVMeFamily`, `com.apple.iokit.IOSCSIParallelFamily`, `com.promise.driver.stex`

**Parts of real Macs**: `com.apple.driver.AppleACPIEC`, `com.apple.driver.AppleConvergedPCI`, `com.apple.driver.AppleEpochManager`, `com.apple.driver.AppleHPM`, `com.apple.driver.AppleIntelLpssDmac`, `com.apple.driver.AppleIntelLpssGspi`, `com.apple.driver.AppleIntelLpssI2C`, `com.apple.driver.AppleIntelLpssI2CController`, `com.apple.driver.AppleIntelLpssSpiController`, `com.apple.driver.AppleMCP89RootPortPM`, `com.apple.driver.AppleMultiFunctionManagerMac`, `com.apple.driver.ApplePIODMA`, `com.apple.driver.ApplePVPanic`, `com.apple.driver.AppleSMCRTC`, `com.apple.driver.AppleSmartBatteryManager`, `com.apple.EXBrightPILKext`, `com.apple.iokit.IOBufferCopyController`, `com.apple.iokit.IOBufferCopyEngineFamily`, `com.apple.driver.IOImageLoader`, `com.apple.iokit.IOSMBusFamily`, `com.apple.iokit.IOSlowAdaptiveClockingFamily`, `com.apple.driver.NVSMU`

**Thunderbolt**: `com.apple.driver.AppleThunderboltDPAdapterFamily`, `com.apple.driver.AppleThunderboltDPInAdapter`, `com.apple.driver.AppleThunderboltDPOutAdapter`, `com.apple.driver.AppleThunderboltNHI`, `com.apple.driver.AppleThunderboltPCIDownAdapter`, `com.apple.driver.AppleThunderboltPCIUpAdapter`, `com.apple.driver.AppleThunderboltUTDM`, `com.apple.iokit.IOThunderboltFamily`

**USB controllers and hubs**: `com.apple.driver.usb.AppleUSBVHCICommon`, `com.apple.driver.usb.AppleUSBVHCICommonBCE`, `com.apple.driver.AppleUSBDisplays`, `com.apple.driver.usb.AppleUSBiBridge`, `com.apple.driver.AppleUSBLegacyHub`, `com.apple.driver.AppleUSBComposite`, `com.apple.iokit.IOUSBUserClient`, `com.apple.driver.usb.AppleUSBEHCI`, `com.apple.driver.usb.AppleUSBEHCIPCI`, `com.apple.driver.usb.AppleUSBHostBillboardDevice`, `com.apple.driver.usb.AppleUSBHostCompositeDevice`, `com.apple.driver.usb.AppleUSBHostiOSDevice`, `com.apple.driver.usb.AppleUSBHub`, `com.apple.driver.AppleUSBMergeNub`, `com.apple.driver.usb.AppleUSBVHCI`, `com.apple.driver.usb.AppleUSBVHCIBCE`, `com.apple.driver.usb.AppleUSBXHCI`, `com.apple.driver.usb.AppleUSBXHCIPCI`

**Wi-Fi**: `com.apple.driver.AppleBCMWLANBusInterfacePCIeMac`, `com.apple.driver.AppleBCMWLANCoreMac`, `com.apple.driver.AppleOLYHALMac`, `com.apple.driver.BCMWLANFirmware4364.Hashstore`, `com.apple.driver.BCMWLANFirmware4377.Hashstore`, `com.apple.driver.BCMWLANFirmware4378.Hashstore`, `com.apple.driver.BCMWLANFirmware4387.Hashstore`, `com.apple.driver.BCMWLANFirmware4388.Hashstore`, `com.apple.iokit.IO80211Family`, `com.apple.driver.corecapture`
