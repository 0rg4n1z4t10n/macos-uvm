/** @file
  PCI root bridge and device protocols for a bus 0 that the VMM has already
  set up: uvm-vmm assigns every BAR and turns decoding on before the firmware
  starts, and its ACPI tables describe those addresses. So this looks for
  devices (two port accesses per empty slot) and changes nothing; a device
  that is not decoding gets its BARs assigned here (other VMMs).

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/UvmPlatform.h>
#include <IndustryStandard/Acpi.h>
#include <IndustryStandard/Pci.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/DebugLib.h>
#include <Library/DevicePathLib.h>
#include <Library/HobLib.h>
#include <Library/IoLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/TimerLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Protocol/PciIo.h>
#include <Protocol/PciRootBridgeIo.h>

#define PCI_ADDRESS_PORT  0xCF8
#define PCI_DATA_PORT     0xCFC

#define DEVICE_ATTRIBUTES  (EFI_PCI_IO_ATTRIBUTE_IO | EFI_PCI_IO_ATTRIBUTE_MEMORY | EFI_PCI_IO_ATTRIBUTE_BUS_MASTER)
#define ACCEPTED_ATTRIBUTES  (DEVICE_ATTRIBUTES | EFI_PCI_IO_ATTRIBUTE_DUAL_ADDRESS_CYCLE | \
                              EFI_PCI_IO_ATTRIBUTE_ISA_MOTHERBOARD_IO | EFI_PCI_IO_ATTRIBUTE_ISA_IO | \
                              EFI_PCI_IO_ATTRIBUTE_VGA_PALETTE_IO | EFI_PCI_IO_ATTRIBUTE_VGA_MEMORY | \
                              EFI_PCI_IO_ATTRIBUTE_VGA_IO | EFI_PCI_IO_ATTRIBUTE_ISA_IO_16 | \
                              EFI_PCI_IO_ATTRIBUTE_VGA_PALETTE_IO_16 | EFI_PCI_IO_ATTRIBUTE_VGA_IO_16)

#define DEVICE_SIGNATURE  SIGNATURE_32 ('u', 'p', 'c', 'i')

typedef struct {
  UINT32                 Signature;
  EFI_HANDLE             Handle;
  EFI_PCI_IO_PROTOCOL    PciIo;
  UINT8                  Device;
  UINT8                  Function;
  UINT16                 Command;
  UINT32                 Id;
  UINT32                 ClassRevision;
  BOOLEAN                BarsRead;
  UINT64                 Bar[PCI_MAX_BAR];
  BOOLEAN                BarIsIo[PCI_MAX_BAR];
  BOOLEAN                BarIs64[PCI_MAX_BAR];
  UINT64                 Attributes;
} UVM_PCI_DEVICE;

#define DEVICE_FROM_PCI_IO(a)  CR (a, UVM_PCI_DEVICE, PciIo, DEVICE_SIGNATURE)

#pragma pack (1)
typedef struct {
  ACPI_HID_DEVICE_PATH        Acpi;
  EFI_DEVICE_PATH_PROTOCOL    End;
} ROOT_DEVICE_PATH;
#pragma pack ()

STATIC ROOT_DEVICE_PATH  mRootPath = {
  {
    { ACPI_DEVICE_PATH, ACPI_DP, { sizeof (ACPI_HID_DEVICE_PATH), 0 } },
    EISA_PNP_ID (0x0A03),
    0
  },
  { END_DEVICE_PATH_TYPE, END_ENTIRE_DEVICE_PATH_SUBTYPE, { sizeof (EFI_DEVICE_PATH_PROTOCOL), 0 } }
};

STATIC UINT32  mNextMmio;
STATIC UINT32  mNextIo = 0xC000;

STATIC
VOID
SelectConfig (
  IN UINTN  Device,
  IN UINTN  Function,
  IN UINTN  Register
  )
{
  IoWrite32 (PCI_ADDRESS_PORT, (UINT32)(BIT31 | (Device << 11) | (Function << 8) | (Register & 0xFC)));
}

STATIC
UINT32
ConfigRead (
  IN UINTN  Device,
  IN UINTN  Function,
  IN UINTN  Register,
  IN UINTN  Size
  )
{
  SelectConfig (Device, Function, Register);
  switch (Size) {
    case 1:
      return IoRead8 (PCI_DATA_PORT + (Register & 3));
    case 2:
      return IoRead16 (PCI_DATA_PORT + (Register & 2));
    default:
      return IoRead32 (PCI_DATA_PORT);
  }
}

STATIC
VOID
ConfigWrite (
  IN UINTN   Device,
  IN UINTN   Function,
  IN UINTN   Register,
  IN UINTN   Size,
  IN UINT32  Value
  )
{
  SelectConfig (Device, Function, Register);
  switch (Size) {
    case 1:
      IoWrite8 (PCI_DATA_PORT + (Register & 3), (UINT8)Value);
      break;
    case 2:
      IoWrite16 (PCI_DATA_PORT + (Register & 2), (UINT16)Value);
      break;
    default:
      IoWrite32 (PCI_DATA_PORT, Value);
  }
}

/**
  Access memory, I/O ports or configuration space the way every EFI PCI
  service does: Width says the size and whether the address or the buffer
  stays put.
**/
typedef enum {
  SpaceMemory,
  SpaceIo,
  SpaceConfig
} ACCESS_SPACE;

STATIC
EFI_STATUS
Access (
  IN     ACCESS_SPACE  Space,
  IN     BOOLEAN       Write,
  IN     UINTN         Width,
  IN     UINT64        Address,
  IN     UINTN         Count,
  IN OUT VOID          *Buffer
  )
{
  UINTN  Size, AddressStep, BufferStep;
  UINT8  *Data;

  if ((Buffer == NULL) || (Width >= EfiPciIoWidthMaximum)) {
    return EFI_INVALID_PARAMETER;
  }

  Size        = (UINTN)1 << (Width & 3);
  AddressStep = ((Width >> 2) == 1) ? 0 : Size;
  BufferStep  = ((Width >> 2) == 2) ? 0 : Size;
  if ((Address & (Size - 1)) != 0) {
    return EFI_UNSUPPORTED;
  }

  if ((Space != SpaceMemory) && (Size == 8)) {
    return EFI_UNSUPPORTED;
  }

  for (Data = Buffer; Count > 0; Count--, Address += AddressStep, Data += BufferStep) {
    UINTN   Device   = (UINTN)(Address >> 16) & 0x1F;
    UINTN   Function = (UINTN)(Address >> 8) & 7;
    UINTN   Register = (UINTN)Address & 0xFF;
    UINT64  Value;

    if (Write) {
      Value = 0;
      CopyMem (&Value, Data, Size);
      switch (Space) {
        case SpaceConfig:
          ConfigWrite (Device, Function, Register, Size, (UINT32)Value);
          break;
        case SpaceIo:
          (Size == 1) ? (VOID)IoWrite8 ((UINTN)Address, (UINT8)Value) :
          (Size == 2) ? (VOID)IoWrite16 ((UINTN)Address, (UINT16)Value) :
          (VOID)IoWrite32 ((UINTN)Address, (UINT32)Value);
          break;
        default:
          (Size == 1) ? (VOID)MmioWrite8 ((UINTN)Address, (UINT8)Value) :
          (Size == 2) ? (VOID)MmioWrite16 ((UINTN)Address, (UINT16)Value) :
          (Size == 4) ? (VOID)MmioWrite32 ((UINTN)Address, (UINT32)Value) :
          (VOID)MmioWrite64 ((UINTN)Address, Value);
      }
    } else {
      switch (Space) {
        case SpaceConfig:
          Value = ConfigRead (Device, Function, Register, Size);
          break;
        case SpaceIo:
          Value = (Size == 1) ? IoRead8 ((UINTN)Address) :
                  (Size == 2) ? IoRead16 ((UINTN)Address) :
                  IoRead32 ((UINTN)Address);
          break;
        default:
          Value = (Size == 1) ? MmioRead8 ((UINTN)Address) :
                  (Size == 2) ? MmioRead16 ((UINTN)Address) :
                  (Size == 4) ? MmioRead32 ((UINTN)Address) :
                  MmioRead64 ((UINTN)Address);
      }

      CopyMem (Data, &Value, Size);
    }
  }

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
Poll (
  IN  ACCESS_SPACE  Space,
  IN  UINTN         Width,
  IN  UINT64        Address,
  IN  UINT64        Mask,
  IN  UINT64        Value,
  IN  UINT64        Delay,
  OUT UINT64        *Result
  )
{
  EFI_STATUS  Status;
  UINT64      Start, Limit;

  if (Width > EfiPciIoWidthUint64) {
    return EFI_INVALID_PARAMETER;
  }

  Limit = MultU64x64 (DivU64x32 (Delay, 10) + 1, DivU64x32 (GetPerformanceCounterProperties (NULL, NULL), 1000000));
  Start = GetPerformanceCounter ();
  do {
    *Result = 0;
    Status  = Access (Space, FALSE, Width, Address, 1, Result);
    if (EFI_ERROR (Status) || ((*Result & Mask) == Value)) {
      return Status;
    }

    MicroSecondDelay (10);
  } while (GetPerformanceCounter () - Start < Limit);

  return EFI_TIMEOUT;
}

STATIC
EFI_STATUS
CopyMemory (
  IN UINTN   Width,
  IN UINT64  Destination,
  IN UINT64  Source,
  IN UINTN   Count
  )
{
  UINTN       Size, Index;
  UINT64      Value;
  BOOLEAN     Backwards;
  EFI_STATUS  Status;

  if (Width > EfiPciIoWidthUint64) {
    return EFI_INVALID_PARAMETER;
  }

  Size      = (UINTN)1 << Width;
  Backwards = Destination > Source;
  Status    = EFI_SUCCESS;
  for (Index = 0; (Index < Count) && !EFI_ERROR (Status); Index++) {
    UINTN  Offset = (Backwards ? Count - 1 - Index : Index) * Size;

    Status = Access (SpaceMemory, FALSE, Width, Source + Offset, 1, &Value);
    if (!EFI_ERROR (Status)) {
      Status = Access (SpaceMemory, TRUE, Width, Destination + Offset, 1, &Value);
    }
  }

  return Status;
}

STATIC
EFI_STATUS
MapBuffer (
  IN     VOID                  *HostAddress,
  IN OUT UINTN                 *NumberOfBytes,
  OUT    EFI_PHYSICAL_ADDRESS  *DeviceAddress,
  OUT    VOID                  **Mapping
  )
{
  if ((HostAddress == NULL) || (NumberOfBytes == NULL) || (DeviceAddress == NULL) || (Mapping == NULL)) {
    return EFI_INVALID_PARAMETER;
  }

  *DeviceAddress = (UINTN)HostAddress;
  *Mapping       = NULL;
  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
AllocateDmaBuffer (
  IN  EFI_MEMORY_TYPE  MemoryType,
  IN  UINTN            Pages,
  OUT VOID             **HostAddress
  )
{
  EFI_PHYSICAL_ADDRESS  Address;
  EFI_STATUS            Status;

  if (HostAddress == NULL) {
    return EFI_INVALID_PARAMETER;
  }

  Address = MAX_UINT32;
  Status  = gBS->AllocatePages (AllocateMaxAddress, MemoryType, Pages, &Address);
  if (!EFI_ERROR (Status)) {
    *HostAddress = (VOID *)(UINTN)Address;
  }

  return Status;
}

//
// EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL
//

STATIC EFI_STATUS EFIAPI
RbPollMem (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_WIDTH Width, IN UINT64 Address,
  IN UINT64 Mask, IN UINT64 Value, IN UINT64 Delay, OUT UINT64 *Result
  )
{
  return Poll (SpaceMemory, Width, Address, Mask, Value, Delay, Result);
}

STATIC EFI_STATUS EFIAPI
RbPollIo (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_WIDTH Width, IN UINT64 Address,
  IN UINT64 Mask, IN UINT64 Value, IN UINT64 Delay, OUT UINT64 *Result
  )
{
  return Poll (SpaceIo, Width, Address, Mask, Value, Delay, Result);
}

#define RB_ACCESS(Name, Space, Write) \
STATIC EFI_STATUS EFIAPI \
Name ( \
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_WIDTH Width, \
  IN UINT64 Address, IN UINTN Count, IN OUT VOID *Buffer \
  ) \
{ \
  return Access (Space, Write, Width, Address, Count, Buffer); \
}

RB_ACCESS (RbMemRead, SpaceMemory, FALSE)
RB_ACCESS (RbMemWrite, SpaceMemory, TRUE)
RB_ACCESS (RbIoRead, SpaceIo, FALSE)
RB_ACCESS (RbIoWrite, SpaceIo, TRUE)

/**
  Configuration space by EFI_PCI_ADDRESS: register in bits 0-7, function in
  8-15, device in 16-23, bus in 24-31, and in 32-63 the register again if it
  doesn't fit in 0-7. There is only bus 0, with 256 registers per function;
  anything else reads as ones and ignores writes.
**/
STATIC
EFI_STATUS
RootConfigAccess (
  IN     BOOLEAN  Write,
  IN     UINTN    Width,
  IN     UINT64   Address,
  IN     UINTN    Count,
  IN OUT VOID     *Buffer
  )
{
  UINT64  Register;

  if ((Buffer == NULL) || (Width >= EfiPciWidthMaximum)) {
    return EFI_INVALID_PARAMETER;
  }

  Register = RShiftU64 (Address, 32);
  if (Register == 0) {
    Register = Address & 0xFF;
  }

  if (((Address & 0xFF000000) != 0) || (Register + (Count << (Width & 3)) > 0x100)) {
    if (!Write) {
      SetMem (Buffer, (((Width >> 2) == 2) ? 1 : Count) << (Width & 3), 0xFF);
    }

    return EFI_SUCCESS;
  }

  return Access (SpaceConfig, Write, Width, (Address & 0x00FFFF00) | Register, Count, Buffer);
}

STATIC EFI_STATUS EFIAPI
RbPciRead (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_WIDTH Width,
  IN UINT64 Address, IN UINTN Count, IN OUT VOID *Buffer
  )
{
  return RootConfigAccess (FALSE, Width, Address, Count, Buffer);
}

STATIC EFI_STATUS EFIAPI
RbPciWrite (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_WIDTH Width,
  IN UINT64 Address, IN UINTN Count, IN OUT VOID *Buffer
  )
{
  return RootConfigAccess (TRUE, Width, Address, Count, Buffer);
}

STATIC EFI_STATUS EFIAPI
RbCopyMem (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_WIDTH Width,
  IN UINT64 Destination, IN UINT64 Source, IN UINTN Count
  )
{
  return CopyMemory (Width, Destination, Source, Count);
}

STATIC EFI_STATUS EFIAPI
RbMap (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL_OPERATION Operation,
  IN VOID *HostAddress, IN OUT UINTN *NumberOfBytes, OUT EFI_PHYSICAL_ADDRESS *DeviceAddress, OUT VOID **Mapping
  )
{
  return MapBuffer (HostAddress, NumberOfBytes, DeviceAddress, Mapping);
}

STATIC EFI_STATUS EFIAPI
RbUnmap (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN VOID *Mapping
  )
{
  return EFI_SUCCESS;
}

STATIC EFI_STATUS EFIAPI
RbAllocateBuffer (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN EFI_ALLOCATE_TYPE Type, IN EFI_MEMORY_TYPE MemoryType,
  IN UINTN Pages, IN OUT VOID **HostAddress, IN UINT64 Attributes
  )
{
  return AllocateDmaBuffer (MemoryType, Pages, HostAddress);
}

STATIC EFI_STATUS EFIAPI
RbFreeBuffer (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN UINTN Pages, IN VOID *HostAddress
  )
{
  return gBS->FreePages ((UINTN)HostAddress, Pages);
}

STATIC EFI_STATUS EFIAPI
RbFlush (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This
  )
{
  return EFI_SUCCESS;
}

STATIC EFI_STATUS EFIAPI
RbGetAttributes (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, OUT UINT64 *Supports, OUT UINT64 *Attributes
  )
{
  if (Supports != NULL) {
    *Supports = 0;
  }

  if (Attributes != NULL) {
    *Attributes = 0;
  }

  return EFI_SUCCESS;
}

STATIC EFI_STATUS EFIAPI
RbSetAttributes (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, IN UINT64 Attributes, IN OUT UINT64 *ResourceBase, IN OUT UINT64 *ResourceLength
  )
{
  return Attributes == 0 ? EFI_SUCCESS : EFI_UNSUPPORTED;
}

#pragma pack (1)
typedef struct {
  EFI_ACPI_ADDRESS_SPACE_DESCRIPTOR    Bus;
  EFI_ACPI_ADDRESS_SPACE_DESCRIPTOR    Mem;
  EFI_ACPI_ADDRESS_SPACE_DESCRIPTOR    Io;
  EFI_ACPI_END_TAG_DESCRIPTOR          End;
} ROOT_RESOURCES;
#pragma pack ()

#define DESCRIPTOR(Type, Granularity, Min, Max)  { \
  ACPI_ADDRESS_SPACE_DESCRIPTOR, sizeof (EFI_ACPI_ADDRESS_SPACE_DESCRIPTOR) - 3, Type, 0, 0, Granularity, Min, Max, 0, (Max) - (Min) + 1 }

STATIC ROOT_RESOURCES  mResources = {
  DESCRIPTOR (ACPI_ADDRESS_SPACE_TYPE_BUS, 0,  0,         0),
  DESCRIPTOR (ACPI_ADDRESS_SPACE_TYPE_MEM, 32, BASE_2GB,  0xFBFFFFFF),
  DESCRIPTOR (ACPI_ADDRESS_SPACE_TYPE_IO,  0,  0x2000,    0xFFFF),
  { ACPI_END_TAG_DESCRIPTOR, 0 }
};

STATIC EFI_STATUS EFIAPI
RbConfiguration (
  IN EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL *This, OUT VOID **Resources
  )
{
  *Resources = &mResources;
  return EFI_SUCCESS;
}

STATIC EFI_PCI_ROOT_BRIDGE_IO_PROTOCOL  mRootBridgeIo = {
  NULL,
  RbPollMem,
  RbPollIo,
  { RbMemRead, RbMemWrite },
  { RbIoRead,  RbIoWrite  },
  { RbPciRead, RbPciWrite },
  RbCopyMem,
  RbMap,
  RbUnmap,
  RbAllocateBuffer,
  RbFreeBuffer,
  RbFlush,
  RbGetAttributes,
  RbSetAttributes,
  RbConfiguration,
  0
};

//
// EFI_PCI_IO_PROTOCOL
//

STATIC
UINT32
DeviceConfig (
  IN UVM_PCI_DEVICE  *Dev,
  IN UINTN           Register,
  IN UINTN           Size
  )
{
  return ConfigRead (Dev->Device, Dev->Function, Register, Size);
}

STATIC
VOID
ReadBars (
  IN OUT UVM_PCI_DEVICE  *Dev
  )
{
  UINTN   Index;
  UINT32  Low;

  if (Dev->BarsRead) {
    return;
  }

  for (Index = 0; Index < PCI_MAX_BAR; Index++) {
    Low = DeviceConfig (Dev, PCI_BASE_ADDRESSREG_OFFSET + Index * 4, 4);
    if ((Low & BIT0) != 0) {
      Dev->BarIsIo[Index] = TRUE;
      Dev->Bar[Index]     = Low & 0xFFFC;
    } else {
      Dev->Bar[Index] = Low & ~0xFU;
      if (((Low & 0x6) == 0x4) && (Index + 1 < PCI_MAX_BAR)) {
        Dev->BarIs64[Index] = TRUE;
        Dev->Bar[Index]    |= LShiftU64 (DeviceConfig (Dev, PCI_BASE_ADDRESSREG_OFFSET + Index * 4 + 4, 4), 32);
        Index++;
      }
    }
  }

  Dev->BarsRead = TRUE;
}

STATIC
EFI_STATUS
BarAddress (
  IN     UVM_PCI_DEVICE  *Dev,
  IN     UINT8           BarIndex,
  IN     ACCESS_SPACE    Space,
  IN OUT UINT64          *Offset
  )
{
  if (BarIndex == EFI_PCI_IO_PASS_THROUGH_BAR) {
    return EFI_SUCCESS;
  }

  if (BarIndex >= PCI_MAX_BAR) {
    return EFI_INVALID_PARAMETER;
  }

  ReadBars (Dev);
  if ((Dev->Bar[BarIndex] == 0) || (Dev->BarIsIo[BarIndex] != (Space == SpaceIo))) {
    return EFI_UNSUPPORTED;
  }

  *Offset += Dev->Bar[BarIndex];
  return EFI_SUCCESS;
}

STATIC
UINT64
BarSize (
  IN UVM_PCI_DEVICE  *Dev,
  IN UINTN           Index
  )
{
  UINTN   Register;
  UINT32  Old, OldHigh, Mask;
  UINT64  Size;

  Register = PCI_BASE_ADDRESSREG_OFFSET + Index * 4;
  Old      = DeviceConfig (Dev, Register, 4);
  ConfigWrite (Dev->Device, Dev->Function, PCI_COMMAND_OFFSET, 2, Dev->Command & ~(EFI_PCI_COMMAND_IO_SPACE | EFI_PCI_COMMAND_MEMORY_SPACE));
  ConfigWrite (Dev->Device, Dev->Function, Register, 4, MAX_UINT32);
  Mask = DeviceConfig (Dev, Register, 4);
  ConfigWrite (Dev->Device, Dev->Function, Register, 4, Old);
  if ((Mask & BIT0) != 0) {
    Size = (UINT16)(~(Mask & 0xFFFC) + 1);
  } else if (((Mask & 0x6) == 0x4) && ((Mask & ~0xFU) == 0)) {
    OldHigh = DeviceConfig (Dev, Register + 4, 4);
    ConfigWrite (Dev->Device, Dev->Function, Register + 4, 4, MAX_UINT32);
    Mask = DeviceConfig (Dev, Register + 4, 4);
    ConfigWrite (Dev->Device, Dev->Function, Register + 4, 4, OldHigh);
    Size = ~LShiftU64 (Mask, 32) + 1;
  } else {
    Size = (UINT32)(~(Mask & ~0xFU) + 1);
  }

  ConfigWrite (Dev->Device, Dev->Function, PCI_COMMAND_OFFSET, 2, Dev->Command);
  return Size;
}

STATIC EFI_STATUS EFIAPI
IoPollMem (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_WIDTH Width, IN UINT8 BarIndex, IN UINT64 Offset,
  IN UINT64 Mask, IN UINT64 Value, IN UINT64 Delay, OUT UINT64 *Result
  )
{
  EFI_STATUS  Status;

  Status = BarAddress (DEVICE_FROM_PCI_IO (This), BarIndex, SpaceMemory, &Offset);
  return EFI_ERROR (Status) ? Status : Poll (SpaceMemory, Width, Offset, Mask, Value, Delay, Result);
}

STATIC EFI_STATUS EFIAPI
IoPollIo (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_WIDTH Width, IN UINT8 BarIndex, IN UINT64 Offset,
  IN UINT64 Mask, IN UINT64 Value, IN UINT64 Delay, OUT UINT64 *Result
  )
{
  EFI_STATUS  Status;

  Status = BarAddress (DEVICE_FROM_PCI_IO (This), BarIndex, SpaceIo, &Offset);
  return EFI_ERROR (Status) ? Status : Poll (SpaceIo, Width, Offset, Mask, Value, Delay, Result);
}

#define IO_ACCESS(Name, Space, Write) \
STATIC EFI_STATUS EFIAPI \
Name ( \
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_WIDTH Width, IN UINT8 BarIndex, \
  IN UINT64 Offset, IN UINTN Count, IN OUT VOID *Buffer \
  ) \
{ \
  EFI_STATUS  Status; \
\
  Status = BarAddress (DEVICE_FROM_PCI_IO (This), BarIndex, Space, &Offset); \
  return EFI_ERROR (Status) ? Status : Access (Space, Write, Width, Offset, Count, Buffer); \
}

IO_ACCESS (IoMemRead, SpaceMemory, FALSE)
IO_ACCESS (IoMemWrite, SpaceMemory, TRUE)
IO_ACCESS (IoIoRead, SpaceIo, FALSE)
IO_ACCESS (IoIoWrite, SpaceIo, TRUE)

STATIC
EFI_STATUS
DeviceConfigAccess (
  IN     UVM_PCI_DEVICE             *Dev,
  IN     BOOLEAN                    Write,
  IN     EFI_PCI_IO_PROTOCOL_WIDTH  Width,
  IN     UINT32                     Offset,
  IN     UINTN                      Count,
  IN OUT VOID                       *Buffer
  )
{
  UINT64  Base;

  if ((Width >= EfiPciIoWidthMaximum) || (Offset > 0xFF) || (Offset + (Count << (Width & 3)) > 0x100)) {
    return EFI_UNSUPPORTED;
  }

  if (Write) {
    Dev->BarsRead = FALSE;
  } else if ((Width == EfiPciIoWidthUint32) && (Count == 1) && ((Offset == PCI_VENDOR_ID_OFFSET) || (Offset == PCI_REVISION_ID_OFFSET))) {
    *(UINT32 *)Buffer = (Offset == PCI_VENDOR_ID_OFFSET) ? Dev->Id : Dev->ClassRevision;
    return EFI_SUCCESS;
  }

  Base = ((UINT32)Dev->Device << 16) | ((UINT32)Dev->Function << 8);

  return Access (SpaceConfig, Write, Width, Base + Offset, Count, Buffer);
}

STATIC EFI_STATUS EFIAPI
IoPciRead (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_WIDTH Width, IN UINT32 Offset, IN UINTN Count, IN OUT VOID *Buffer
  )
{
  return DeviceConfigAccess (DEVICE_FROM_PCI_IO (This), FALSE, Width, Offset, Count, Buffer);
}

STATIC EFI_STATUS EFIAPI
IoPciWrite (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_WIDTH Width, IN UINT32 Offset, IN UINTN Count, IN OUT VOID *Buffer
  )
{
  UVM_PCI_DEVICE  *Dev;
  EFI_STATUS      Status;

  Dev    = DEVICE_FROM_PCI_IO (This);
  Status = DeviceConfigAccess (Dev, TRUE, Width, Offset, Count, Buffer);
  if (!EFI_ERROR (Status) && (Offset <= PCI_COMMAND_OFFSET + 1)) {
    Dev->Command = (UINT16)DeviceConfig (Dev, PCI_COMMAND_OFFSET, 2);
  }

  return Status;
}

STATIC EFI_STATUS EFIAPI
IoCopyMem (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_WIDTH Width, IN UINT8 DestinationBar, IN UINT64 Destination,
  IN UINT8 SourceBar, IN UINT64 Source, IN UINTN Count
  )
{
  EFI_STATUS  Status;

  Status = BarAddress (DEVICE_FROM_PCI_IO (This), DestinationBar, SpaceMemory, &Destination);
  if (!EFI_ERROR (Status)) {
    Status = BarAddress (DEVICE_FROM_PCI_IO (This), SourceBar, SpaceMemory, &Source);
  }

  return EFI_ERROR (Status) ? Status : CopyMemory (Width, Destination, Source, Count);
}

STATIC EFI_STATUS EFIAPI
IoMap (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_OPERATION Operation, IN VOID *HostAddress,
  IN OUT UINTN *NumberOfBytes, OUT EFI_PHYSICAL_ADDRESS *DeviceAddress, OUT VOID **Mapping
  )
{
  return MapBuffer (HostAddress, NumberOfBytes, DeviceAddress, Mapping);
}

STATIC EFI_STATUS EFIAPI
IoUnmap (
  IN EFI_PCI_IO_PROTOCOL *This, IN VOID *Mapping
  )
{
  return EFI_SUCCESS;
}

STATIC EFI_STATUS EFIAPI
IoAllocateBuffer (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_ALLOCATE_TYPE Type, IN EFI_MEMORY_TYPE MemoryType, IN UINTN Pages,
  OUT VOID **HostAddress, IN UINT64 Attributes
  )
{
  return AllocateDmaBuffer (MemoryType, Pages, HostAddress);
}

STATIC EFI_STATUS EFIAPI
IoFreeBuffer (
  IN EFI_PCI_IO_PROTOCOL *This, IN UINTN Pages, IN VOID *HostAddress
  )
{
  return gBS->FreePages ((UINTN)HostAddress, Pages);
}

STATIC EFI_STATUS EFIAPI
IoFlush (
  IN EFI_PCI_IO_PROTOCOL *This
  )
{
  return EFI_SUCCESS;
}

STATIC EFI_STATUS EFIAPI
IoGetLocation (
  IN EFI_PCI_IO_PROTOCOL *This, OUT UINTN *Segment, OUT UINTN *Bus, OUT UINTN *Device, OUT UINTN *Function
  )
{
  UVM_PCI_DEVICE  *Dev;

  if ((Segment == NULL) || (Bus == NULL) || (Device == NULL) || (Function == NULL)) {
    return EFI_INVALID_PARAMETER;
  }

  Dev       = DEVICE_FROM_PCI_IO (This);
  *Segment  = 0;
  *Bus      = 0;
  *Device   = Dev->Device;
  *Function = Dev->Function;
  return EFI_SUCCESS;
}

STATIC
VOID
SetCommand (
  IN OUT UVM_PCI_DEVICE  *Dev,
  IN     UINT64          Attributes,
  IN     BOOLEAN         Enable
  )
{
  UINT16  Bits, Command;

  Bits = 0;
  if ((Attributes & EFI_PCI_IO_ATTRIBUTE_IO) != 0) {
    Bits |= EFI_PCI_COMMAND_IO_SPACE;
  }

  if ((Attributes & EFI_PCI_IO_ATTRIBUTE_MEMORY) != 0) {
    Bits |= EFI_PCI_COMMAND_MEMORY_SPACE;
  }

  if ((Attributes & EFI_PCI_IO_ATTRIBUTE_BUS_MASTER) != 0) {
    Bits |= EFI_PCI_COMMAND_BUS_MASTER;
  }

  Command = Enable ? (Dev->Command | Bits) : (Dev->Command & ~Bits);
  if (Command != Dev->Command) {
    Dev->Command = Command;
    ConfigWrite (Dev->Device, Dev->Function, PCI_COMMAND_OFFSET, 2, Command);
  }
}

STATIC EFI_STATUS EFIAPI
IoAttributes (
  IN EFI_PCI_IO_PROTOCOL *This, IN EFI_PCI_IO_PROTOCOL_ATTRIBUTE_OPERATION Operation, IN UINT64 Attributes, OUT UINT64 *Result
  )
{
  UVM_PCI_DEVICE  *Dev;

  Dev = DEVICE_FROM_PCI_IO (This);
  switch (Operation) {
    case EfiPciIoAttributeOperationGet:
    case EfiPciIoAttributeOperationSupported:
      if (Result == NULL) {
        return EFI_INVALID_PARAMETER;
      }

      *Result = Operation == EfiPciIoAttributeOperationGet ? Dev->Attributes :
                (DEVICE_ATTRIBUTES | EFI_PCI_IO_ATTRIBUTE_DUAL_ADDRESS_CYCLE);
      return EFI_SUCCESS;
    case EfiPciIoAttributeOperationSet:
      if ((Attributes & ~(UINT64)ACCEPTED_ATTRIBUTES) != 0) {
        return EFI_UNSUPPORTED;
      }

      SetCommand (Dev, Attributes, TRUE);
      SetCommand (Dev, DEVICE_ATTRIBUTES & ~Attributes, FALSE);
      Dev->Attributes = Attributes;
      return EFI_SUCCESS;
    case EfiPciIoAttributeOperationEnable:
    case EfiPciIoAttributeOperationDisable:
      if ((Attributes & ~(UINT64)ACCEPTED_ATTRIBUTES) != 0) {
        return EFI_UNSUPPORTED;
      }

      if (Operation == EfiPciIoAttributeOperationEnable) {
        SetCommand (Dev, Attributes, TRUE);
        Dev->Attributes |= Attributes;
      } else {
        SetCommand (Dev, Attributes, FALSE);
        Dev->Attributes &= ~Attributes;
      }

      return EFI_SUCCESS;
    default:
      return EFI_INVALID_PARAMETER;
  }
}

STATIC EFI_STATUS EFIAPI
IoGetBarAttributes (
  IN EFI_PCI_IO_PROTOCOL *This, IN UINT8 BarIndex, OUT UINT64 *Supports OPTIONAL, OUT VOID **Resources OPTIONAL
  )
{
  UVM_PCI_DEVICE                     *Dev;
  EFI_ACPI_ADDRESS_SPACE_DESCRIPTOR  *Descriptor;
  EFI_ACPI_END_TAG_DESCRIPTOR        *End;

  if (((Supports == NULL) && (Resources == NULL)) || (BarIndex >= PCI_MAX_BAR)) {
    return EFI_INVALID_PARAMETER;
  }

  Dev = DEVICE_FROM_PCI_IO (This);
  ReadBars (Dev);
  if (Supports != NULL) {
    *Supports = 0;
  }

  if (Resources == NULL) {
    return EFI_SUCCESS;
  }

  Descriptor = AllocateZeroPool (sizeof (*Descriptor) + sizeof (*End));
  if (Descriptor == NULL) {
    return EFI_OUT_OF_RESOURCES;
  }

  End = (EFI_ACPI_END_TAG_DESCRIPTOR *)Descriptor;
  if (Dev->Bar[BarIndex] != 0) {
    Descriptor->Desc                  = ACPI_ADDRESS_SPACE_DESCRIPTOR;
    Descriptor->Len                   = sizeof (*Descriptor) - 3;
    Descriptor->ResType               = Dev->BarIsIo[BarIndex] ? ACPI_ADDRESS_SPACE_TYPE_IO : ACPI_ADDRESS_SPACE_TYPE_MEM;
    Descriptor->AddrSpaceGranularity  = Dev->BarIsIo[BarIndex] ? 0 : (Dev->BarIs64[BarIndex] ? 64 : 32);
    Descriptor->AddrRangeMin          = Dev->Bar[BarIndex];
    Descriptor->AddrLen               = BarSize (Dev, BarIndex);
    Descriptor->AddrRangeMax          = Descriptor->AddrLen - 1;
    End                               = (EFI_ACPI_END_TAG_DESCRIPTOR *)(Descriptor + 1);
  }

  End->Desc  = ACPI_END_TAG_DESCRIPTOR;
  *Resources = Descriptor;
  return EFI_SUCCESS;
}

STATIC EFI_STATUS EFIAPI
IoSetBarAttributes (
  IN EFI_PCI_IO_PROTOCOL *This, IN UINT64 Attributes, IN UINT8 BarIndex, IN OUT UINT64 *Offset, IN OUT UINT64 *Length
  )
{
  return EFI_UNSUPPORTED;
}

STATIC CONST EFI_PCI_IO_PROTOCOL  mPciIoTemplate = {
  IoPollMem,
  IoPollIo,
  { IoMemRead, IoMemWrite },
  { IoIoRead,  IoIoWrite  },
  { IoPciRead, IoPciWrite },
  IoCopyMem,
  IoMap,
  IoUnmap,
  IoAllocateBuffer,
  IoFreeBuffer,
  IoFlush,
  IoGetLocation,
  IoAttributes,
  IoGetBarAttributes,
  IoSetBarAttributes,
  0,
  NULL
};

STATIC
VOID
AssignBars (
  IN OUT UVM_PCI_DEVICE  *Dev
  )
{
  UINTN    Index;
  UINT32   Low;
  UINT64   Size;
  UINT32   *Next;
  BOOLEAN  Is64;

  for (Index = 0; Index < PCI_MAX_BAR; Index++) {
    Size = BarSize (Dev, Index);
    if ((Size == 0) || (Size > SIZE_256MB)) {
      continue;
    }

    ConfigWrite (Dev->Device, Dev->Function, PCI_BASE_ADDRESSREG_OFFSET + Index * 4, 4, MAX_UINT32);
    Low   = DeviceConfig (Dev, PCI_BASE_ADDRESSREG_OFFSET + Index * 4, 4);
    Is64  = ((Low & BIT0) == 0) && ((Low & 0x6) == 0x4);
    Next  = ((Low & BIT0) != 0) ? &mNextIo : &mNextMmio;
    *Next = ALIGN_VALUE (*Next, (UINT32)Size);
    ConfigWrite (Dev->Device, Dev->Function, PCI_BASE_ADDRESSREG_OFFSET + Index * 4, 4, *Next);
    *Next += (UINT32)Size;
    if (Is64) {
      Index++;
      ConfigWrite (Dev->Device, Dev->Function, PCI_BASE_ADDRESSREG_OFFSET + Index * 4, 4, 0);
    }
  }

  SetCommand (Dev, EFI_PCI_IO_ATTRIBUTE_IO | EFI_PCI_IO_ATTRIBUTE_MEMORY, TRUE);
}

STATIC
VOID
AddDevice (
  IN UINTN   Device,
  IN UINTN   Function,
  IN UINT32  Id
  )
{
  UVM_PCI_DEVICE            *Dev;
  PCI_DEVICE_PATH           Node;
  EFI_DEVICE_PATH_PROTOCOL  *Path;

  Dev = AllocateZeroPool (sizeof (*Dev));
  if (Dev == NULL) {
    return;
  }

  Dev->Signature     = DEVICE_SIGNATURE;
  Dev->Device        = (UINT8)Device;
  Dev->Function      = (UINT8)Function;
  Dev->Id            = Id;
  Dev->ClassRevision = DeviceConfig (Dev, PCI_REVISION_ID_OFFSET, 4);
  Dev->Command       = (UINT16)DeviceConfig (Dev, PCI_COMMAND_OFFSET, 2);
  CopyMem (&Dev->PciIo, &mPciIoTemplate, sizeof (Dev->PciIo));
  if (((Dev->ClassRevision >> 24) != PCI_CLASS_BRIDGE) && ((Dev->Command & (EFI_PCI_COMMAND_IO_SPACE | EFI_PCI_COMMAND_MEMORY_SPACE)) == 0)) {
    AssignBars (Dev);
  }

  Node.Header.Type    = HARDWARE_DEVICE_PATH;
  Node.Header.SubType = HW_PCI_DP;
  SetDevicePathNodeLength (&Node.Header, sizeof (Node));
  Node.Device   = (UINT8)Device;
  Node.Function = (UINT8)Function;
  Path          = AppendDevicePathNode ((EFI_DEVICE_PATH_PROTOCOL *)&mRootPath, &Node.Header);
  gBS->InstallMultipleProtocolInterfaces (
         &Dev->Handle,
         &gEfiDevicePathProtocolGuid,
         Path,
         &gEfiPciIoProtocolGuid,
         &Dev->PciIo,
         NULL
         );
}

EFI_STATUS
EFIAPI
UvmPciEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  UVM_PLATFORM  *Platform;
  UINTN         Device, Function, Functions;
  UINT32        Id;
  EFI_HANDLE    Handle;

  Platform  = UVM_GET_PLATFORM ();
  mNextMmio = (UINT32)MAX (Platform->LowMemory, 0xC0000000);

  for (Device = 0; Device <= PCI_MAX_DEVICE; Device++) {
    Functions = 1;
    for (Function = 0; Function < Functions; Function++) {
      Id = ConfigRead (Device, Function, PCI_VENDOR_ID_OFFSET, 4);
      if (Id == MAX_UINT32) {
        continue;
      }

      if ((Function == 0) && ((ConfigRead (Device, 0, PCI_HEADER_TYPE_OFFSET, 1) & HEADER_TYPE_MULTI_FUNCTION) != 0)) {
        Functions = PCI_MAX_FUNC + 1;
      }

      AddDevice (Device, Function, Id);
    }
  }

  Handle = NULL;
  return gBS->InstallMultipleProtocolInterfaces (
                &Handle,
                &gEfiDevicePathProtocolGuid,
                &mRootPath,
                &gEfiPciRootBridgeIoProtocolGuid,
                &mRootBridgeIo,
                NULL
                );
}
