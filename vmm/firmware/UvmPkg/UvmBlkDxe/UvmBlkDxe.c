/** @file
  Disks through uvm-vmm's request port: one port write per transfer, however
  long, straight into the caller's buffer.

  Every AHCI and virtio-blk function on bus 0 whose slot the VMM knows gets a
  BlockIo with the device path that edk2's own drivers would give it, so boot
  loaders can't tell the difference. There is no driver binding: nothing else
  in this firmware claims those functions.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/UvmPlatform.h>
#include <IndustryStandard/Pci.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/DebugLib.h>
#include <Library/DevicePathLib.h>
#include <Library/HobLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Protocol/BlockIo.h>
#include <Protocol/DevicePath.h>
#include <Protocol/PciIo.h>
#include <UvmPorts.h>

#define VIRTIO_VENDOR_ID         0x1AF4
#define VIRTIO_BLK_TRANSITIONAL  0x1001
#define VIRTIO_BLK_MODERN        0x1042

#define DISK_SIGNATURE  SIGNATURE_32 ('u', 'b', 'l', 'k')

typedef struct {
  UINT32                   Signature;
  UINT32                   Slot;
  EFI_BLOCK_IO_PROTOCOL    BlockIo;
  EFI_BLOCK_IO_MEDIA       Media;
} UVM_DISK;

#define DISK_FROM_BLOCK_IO(a)  CR (a, UVM_DISK, BlockIo, DISK_SIGNATURE)

#define BOUNCE_SIZE  SIZE_64KB

STATIC UVM_BLK_REQUEST  *mRequest;
STATIC VOID             *mBounce;

/**
  Hand a request to the VMM. Raising the TPL keeps another caller from
  reusing the shared request while it is being filled in.
**/
STATIC
EFI_STATUS
Request (
  IN UINT32  Op,
  IN UINT32  Slot,
  IN UINT64  Offset,
  IN VOID    *Buffer,
  IN UINT64  Length
  )
{
  EFI_TPL     Tpl;
  EFI_STATUS  Status;

  Tpl              = gBS->RaiseTPL (TPL_HIGH_LEVEL);
  mRequest->Op     = Op;
  mRequest->Slot   = Slot;
  mRequest->Offset = Offset;
  mRequest->Gpa    = (UINTN)Buffer;
  mRequest->Length = Length;
  mRequest->Status = MAX_UINT32;
  IoWrite32 (UVM_PORT_BLK, (UINT32)(UINTN)mRequest);
  MemoryFence ();
  Status = (*(volatile UINT32 *)&mRequest->Status == 0) ? EFI_SUCCESS : EFI_DEVICE_ERROR;
  gBS->RestoreTPL (Tpl);
  return Status;
}

/**
  Do a transfer again through RAM, for the odd buffer that isn't RAM (a
  framebuffer, for example), which the VMM refuses.
**/
STATIC
EFI_STATUS
BouncedRequest (
  IN UINT32  Op,
  IN UINT32  Slot,
  IN UINT64  Offset,
  IN UINT8   *Buffer,
  IN UINTN   Length
  )
{
  UINTN       Chunk;
  EFI_STATUS  Status;

  if (mBounce == NULL) {
    mBounce = AllocatePool (BOUNCE_SIZE);
    if (mBounce == NULL) {
      return EFI_DEVICE_ERROR;
    }
  }

  for (Status = EFI_SUCCESS; (Length > 0) && !EFI_ERROR (Status); Length -= Chunk) {
    Chunk = MIN (Length, BOUNCE_SIZE);
    if (Op == UVM_BLK_WRITE) {
      CopyMem (mBounce, Buffer, Chunk);
    }

    Status = Request (Op, Slot, Offset, mBounce, Chunk);
    if (Op == UVM_BLK_READ) {
      CopyMem (Buffer, mBounce, Chunk);
    }

    Offset += Chunk;
    Buffer += Chunk;
  }

  return Status;
}

STATIC
EFI_STATUS
Transfer (
  IN UINT32                 Op,
  IN EFI_BLOCK_IO_PROTOCOL  *This,
  IN UINT32                 MediaId,
  IN EFI_LBA                Lba,
  IN UINTN                  BufferSize,
  IN VOID                   *Buffer
  )
{
  UVM_DISK    *Disk;
  UINT64      Offset;
  UINTN       Length;
  UINTN       BlockSize;
  EFI_STATUS  Status;

  Disk      = DISK_FROM_BLOCK_IO (This);
  BlockSize = Disk->Media.BlockSize;
  if (MediaId != Disk->Media.MediaId) {
    return EFI_MEDIA_CHANGED;
  }

  if ((Op == UVM_BLK_WRITE) && Disk->Media.ReadOnly) {
    return EFI_WRITE_PROTECTED;
  }

  if (Buffer == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  if (BufferSize == 0) {
    return EFI_SUCCESS;
  }

  if (BufferSize % BlockSize != 0) {
    return EFI_BAD_BUFFER_SIZE;
  }

  if ((Lba > Disk->Media.LastBlock) || (BufferSize / BlockSize > Disk->Media.LastBlock - Lba + 1)) {
    return EFI_INVALID_PARAMETER;
  }

  Offset = MultU64x64 (Lba, BlockSize);
  do {
    Length = MIN (BufferSize, UVM_BLK_MAX_LENGTH);
    Status = Request (Op, Disk->Slot, Offset, Buffer, Length);
    if (EFI_ERROR (Status)) {
      Status = BouncedRequest (Op, Disk->Slot, Offset, Buffer, Length);
    }

    if (EFI_ERROR (Status)) {
      return Status;
    }

    Offset     += Length;
    Buffer      = (UINT8 *)Buffer + Length;
    BufferSize -= Length;
  } while (BufferSize > 0);

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
Reset (
  IN EFI_BLOCK_IO_PROTOCOL  *This,
  IN BOOLEAN                ExtendedVerification
  )
{
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
ReadBlocks (
  IN  EFI_BLOCK_IO_PROTOCOL  *This,
  IN  UINT32                 MediaId,
  IN  EFI_LBA                Lba,
  IN  UINTN                  BufferSize,
  OUT VOID                   *Buffer
  )
{
  return Transfer (UVM_BLK_READ, This, MediaId, Lba, BufferSize, Buffer);
}

STATIC
EFI_STATUS
EFIAPI
WriteBlocks (
  IN EFI_BLOCK_IO_PROTOCOL  *This,
  IN UINT32                 MediaId,
  IN EFI_LBA                Lba,
  IN UINTN                  BufferSize,
  IN VOID                   *Buffer
  )
{
  return Transfer (UVM_BLK_WRITE, This, MediaId, Lba, BufferSize, Buffer);
}

STATIC
EFI_STATUS
EFIAPI
FlushBlocks (
  IN EFI_BLOCK_IO_PROTOCOL  *This
  )
{
  UVM_DISK  *Disk;

  Disk = DISK_FROM_BLOCK_IO (This);
  return Disk->Media.ReadOnly ? EFI_SUCCESS : Request (UVM_BLK_FLUSH, Disk->Slot, 0, NULL, 0);
}

STATIC
VOID
AddDisk (
  IN EFI_HANDLE           Controller,
  IN EFI_PCI_IO_PROTOCOL  *PciIo
  )
{
  UINT32                    Id, Class;
  UINTN                     Segment, Bus, Device, Function;
  BOOLEAN                   Ahci;
  UVM_DISK                  *Disk;
  EFI_HANDLE                Handle;
  SATA_DEVICE_PATH          Sata;
  EFI_DEVICE_PATH_PROTOCOL  *Path;

  PciIo->GetLocation (PciIo, &Segment, &Bus, &Device, &Function);
  if ((Bus != 0) || (Function != 0)) {
    return;
  }

  PciIo->Pci.Read (PciIo, EfiPciIoWidthUint32, PCI_VENDOR_ID_OFFSET, 1, &Id);
  if ((Id != (VIRTIO_VENDOR_ID | (VIRTIO_BLK_TRANSITIONAL << 16))) && (Id != (VIRTIO_VENDOR_ID | (VIRTIO_BLK_MODERN << 16)))) {
    PciIo->Pci.Read (PciIo, EfiPciIoWidthUint32, PCI_REVISION_ID_OFFSET, 1, &Class);
    if ((Class >> 16) != ((PCI_CLASS_MASS_STORAGE << 8) | PCI_CLASS_MASS_STORAGE_SATADPA)) {
      return;
    }

    Ahci = TRUE;
  } else {
    Ahci = FALSE;
  }

  if (EFI_ERROR (Request (UVM_BLK_INFO, (UINT32)Device, 0, NULL, 0)) || (mRequest->Sector == 0) || (mRequest->Size < mRequest->Sector)) {
    return;
  }

  Disk = AllocateZeroPool (sizeof (*Disk));
  if (Disk == NULL) {
    return;
  }

  Disk->Signature           = DISK_SIGNATURE;
  Disk->Slot                = (UINT32)Device;
  Disk->Media.MediaId       = 0;
  Disk->Media.MediaPresent  = TRUE;
  Disk->Media.ReadOnly      = (mRequest->Flags & UVM_BLK_FLAG_READ_ONLY) != 0;
  Disk->Media.BlockSize     = mRequest->Sector;
  Disk->Media.LastBlock     = DivU64x32 (mRequest->Size, mRequest->Sector) - 1;
  Disk->BlockIo.Revision    = EFI_BLOCK_IO_PROTOCOL_REVISION;
  Disk->BlockIo.Media       = &Disk->Media;
  Disk->BlockIo.Reset       = Reset;
  Disk->BlockIo.ReadBlocks  = ReadBlocks;
  Disk->BlockIo.WriteBlocks = WriteBlocks;
  Disk->BlockIo.FlushBlocks = FlushBlocks;

  if (!Ahci) {
    gBS->InstallProtocolInterface (&Controller, &gEfiBlockIoProtocolGuid, EFI_NATIVE_INTERFACE, &Disk->BlockIo);
    return;
  }

  Sata.Header.Type    = MESSAGING_DEVICE_PATH;
  Sata.Header.SubType = MSG_SATA_DP;
  SetDevicePathNodeLength (&Sata.Header, sizeof (Sata));
  Sata.HBAPortNumber            = 0;
  Sata.PortMultiplierPortNumber = 0xFFFF;
  Sata.Lun                      = 0;

  Path   = AppendDevicePathNode (DevicePathFromHandle (Controller), &Sata.Header);
  Handle = NULL;
  gBS->InstallMultipleProtocolInterfaces (
         &Handle,
         &gEfiDevicePathProtocolGuid,
         Path,
         &gEfiBlockIoProtocolGuid,
         &Disk->BlockIo,
         NULL
         );
}

EFI_STATUS
EFIAPI
UvmBlkEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  UVM_PLATFORM          *Platform;
  EFI_PHYSICAL_ADDRESS  Memory;
  EFI_HANDLE            *Handles;
  UINTN                 Count, Index;
  EFI_PCI_IO_PROTOCOL   *PciIo;
  EFI_STATUS            Status;

  Platform = UVM_GET_PLATFORM ();
  if (!Platform->HasPorts) {
    return EFI_UNSUPPORTED;
  }

  Status = gBS->LocateHandleBuffer (ByProtocol, &gEfiPciIoProtocolGuid, NULL, &Count, &Handles);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  Memory = MAX_UINT32;
  Status = gBS->AllocatePages (AllocateMaxAddress, EfiBootServicesData, 1, &Memory);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  mRequest = (UVM_BLK_REQUEST *)(UINTN)Memory;
  for (Index = 0; Index < Count; Index++) {
    gBS->HandleProtocol (Handles[Index], &gEfiPciIoProtocolGuid, (VOID **)&PciIo);
    AddDisk (Handles[Index], PciIo);
  }

  FreePool (Handles);
  return EFI_SUCCESS;
}
