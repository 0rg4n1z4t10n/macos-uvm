/** @file
  Graphics output on bhyve's framebuffer, if the VM has one. The screen is not
  cleared: the VMM's memory starts out black, and clearing it would touch
  every page of it.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <IndustryStandard/Acpi.h>
#include <IndustryStandard/Pci.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/DevicePathLib.h>
#include <Library/IoLib.h>
#include <Library/UefiBootServicesTableLib.h>
#include <Protocol/DevicePath.h>
#include <Protocol/GraphicsOutput.h>
#include <Protocol/PciIo.h>

#define FBUF_ID         0x40FBFB5D
#define FBUF_REG_SIZE   0
#define FBUF_REG_MODE   4

typedef struct {
  UINT16    Width;
  UINT16    Height;
} RESOLUTION;

/* The first entry becomes what the VM was started with. */
STATIC RESOLUTION  mResolutions[] = {
  { 0,    0    },
  { 1920, 1200 },
  { 1920, 1080 },
  { 1600, 1200 },
  { 1600, 900  },
  { 1280, 1024 },
  { 1280, 800  },
  { 1280, 720  },
  { 1024, 768  },
  { 800,  600  },
  { 640,  480  }
};

STATIC UINTN                                 mRegisters;
STATIC EFI_GRAPHICS_OUTPUT_MODE_INFORMATION  mInfo;
STATIC EFI_GRAPHICS_OUTPUT_PROTOCOL_MODE     mMode = { ARRAY_SIZE (mResolutions), 0, &mInfo, sizeof (mInfo) };

STATIC
VOID
FillInfo (
  IN  UINT32                                Mode,
  OUT EFI_GRAPHICS_OUTPUT_MODE_INFORMATION  *Info
  )
{
  ZeroMem (Info, sizeof (*Info));
  Info->HorizontalResolution = mResolutions[Mode].Width;
  Info->VerticalResolution   = mResolutions[Mode].Height;
  Info->PixelFormat          = PixelBlueGreenRedReserved8BitPerColor;
  Info->PixelsPerScanLine    = mResolutions[Mode].Width;
}

STATIC
EFI_STATUS
EFIAPI
GopQueryMode (
  IN  EFI_GRAPHICS_OUTPUT_PROTOCOL          *This,
  IN  UINT32                                ModeNumber,
  OUT UINTN                                 *SizeOfInfo,
  OUT EFI_GRAPHICS_OUTPUT_MODE_INFORMATION  **Info
  )
{
  EFI_STATUS  Status;

  if ((SizeOfInfo == NULL) || (Info == NULL) || (ModeNumber >= mMode.MaxMode)) {
    return EFI_INVALID_PARAMETER;
  }

  Status = gBS->AllocatePool (EfiBootServicesData, sizeof (**Info), (VOID **)Info);
  if (!EFI_ERROR (Status)) {
    *SizeOfInfo = sizeof (**Info);
    FillInfo (ModeNumber, *Info);
  }

  return Status;
}

STATIC
VOID
SelectMode (
  IN UINT32  Mode
  )
{
  mMode.Mode            = Mode;
  mMode.FrameBufferSize = (UINTN)mResolutions[Mode].Width * mResolutions[Mode].Height * 4;
  FillInfo (Mode, &mInfo);
}

STATIC
EFI_STATUS
EFIAPI
GopSetMode (
  IN EFI_GRAPHICS_OUTPUT_PROTOCOL  *This,
  IN UINT32                        ModeNumber
  )
{
  if (ModeNumber >= mMode.MaxMode) {
    return EFI_UNSUPPORTED;
  }

  if (ModeNumber != mMode.Mode) {
    MmioWrite16 (mRegisters + FBUF_REG_MODE, mResolutions[ModeNumber].Width);
    MmioWrite16 (mRegisters + FBUF_REG_MODE + 2, mResolutions[ModeNumber].Height);
    SelectMode (ModeNumber);
    ZeroMem ((VOID *)(UINTN)mMode.FrameBufferBase, mMode.FrameBufferSize);
  }

  return EFI_SUCCESS;
}

STATIC
EFI_STATUS
EFIAPI
GopBlt (
  IN  EFI_GRAPHICS_OUTPUT_PROTOCOL       *This,
  IN  EFI_GRAPHICS_OUTPUT_BLT_PIXEL      *BltBuffer OPTIONAL,
  IN  EFI_GRAPHICS_OUTPUT_BLT_OPERATION  BltOperation,
  IN  UINTN                              SourceX,
  IN  UINTN                              SourceY,
  IN  UINTN                              DestinationX,
  IN  UINTN                              DestinationY,
  IN  UINTN                              Width,
  IN  UINTN                              Height,
  IN  UINTN                              Delta OPTIONAL
  )
{
  UINTN    ScreenWidth, ScreenHeight, ScreenLine, Line, Row;
  UINT32   *Screen;
  BOOLEAN  FromScreen, ToScreen;

  if ((BltOperation >= EfiGraphicsOutputBltOperationMax) || (Width == 0) || (Height == 0)) {
    return EFI_INVALID_PARAMETER;
  }

  ScreenWidth  = mInfo.HorizontalResolution;
  ScreenHeight = mInfo.VerticalResolution;
  FromScreen   = (BltOperation == EfiBltVideoToBltBuffer) || (BltOperation == EfiBltVideoToVideo);
  ToScreen     = BltOperation != EfiBltVideoToBltBuffer;
  if ((FromScreen && ((SourceX > ScreenWidth) || (Width > ScreenWidth - SourceX) || (SourceY > ScreenHeight) || (Height > ScreenHeight - SourceY))) ||
      (ToScreen && ((DestinationX > ScreenWidth) || (Width > ScreenWidth - DestinationX) || (DestinationY > ScreenHeight) || (Height > ScreenHeight - DestinationY))) ||
      ((BltOperation != EfiBltVideoToVideo) && (BltBuffer == NULL)))
  {
    return EFI_INVALID_PARAMETER;
  }

  Screen     = (UINT32 *)(UINTN)mMode.FrameBufferBase;
  ScreenLine = mInfo.PixelsPerScanLine;
  Line       = (Delta == 0) ? Width : Delta / sizeof (*BltBuffer);
  for (Row = 0; Row < Height; Row++) {
    switch (BltOperation) {
      case EfiBltVideoFill:
        SetMem32 (Screen + (DestinationY + Row) * ScreenLine + DestinationX, Width * 4, *(UINT32 *)BltBuffer);
        break;
      case EfiBltVideoToBltBuffer:
        CopyMem (BltBuffer + (DestinationY + Row) * Line + DestinationX, Screen + (SourceY + Row) * ScreenLine + SourceX, Width * 4);
        break;
      case EfiBltBufferToVideo:
        CopyMem (Screen + (DestinationY + Row) * ScreenLine + DestinationX, BltBuffer + (SourceY + Row) * Line + SourceX, Width * 4);
        break;
      default:
        if (DestinationY > SourceY) {
          CopyMem (Screen + (DestinationY + Height - 1 - Row) * ScreenLine + DestinationX, Screen + (SourceY + Height - 1 - Row) * ScreenLine + SourceX, Width * 4);
        } else {
          CopyMem (Screen + (DestinationY + Row) * ScreenLine + DestinationX, Screen + (SourceY + Row) * ScreenLine + SourceX, Width * 4);
        }
    }
  }

  return EFI_SUCCESS;
}

STATIC EFI_GRAPHICS_OUTPUT_PROTOCOL  mGop = { GopQueryMode, GopSetMode, GopBlt, &mMode };

EFI_STATUS
EFIAPI
UvmFbufEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  EFI_HANDLE            *Handles, Handle;
  UINTN                 Count, Index;
  EFI_PCI_IO_PROTOCOL   *PciIo;
  UINT32                Id, Bars[2], Resolution, Size;
  ACPI_ADR_DEVICE_PATH  Display;
  EFI_STATUS            Status;

  Status = gBS->LocateHandleBuffer (ByProtocol, &gEfiPciIoProtocolGuid, NULL, &Count, &Handles);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  for (Index = 0; Index < Count; Index++) {
    gBS->HandleProtocol (Handles[Index], &gEfiPciIoProtocolGuid, (VOID **)&PciIo);
    PciIo->Pci.Read (PciIo, EfiPciIoWidthUint32, PCI_VENDOR_ID_OFFSET, 1, &Id);
    if (Id == FBUF_ID) {
      break;
    }
  }

  if (Index == Count) {
    return EFI_NOT_FOUND;
  }

  PciIo->Pci.Read (PciIo, EfiPciIoWidthUint32, PCI_BASE_ADDRESSREG_OFFSET, 2, Bars);
  mRegisters            = Bars[0] & ~0xFU;
  mMode.FrameBufferBase = Bars[1] & ~0xFU;
  Size                  = MmioRead32 (mRegisters + FBUF_REG_SIZE);
  Resolution            = MmioRead32 (mRegisters + FBUF_REG_MODE);
  mResolutions[0].Width  = (UINT16)Resolution;
  mResolutions[0].Height = (UINT16)(Resolution >> 16);
  if ((mRegisters == 0) || (mMode.FrameBufferBase == 0) || (Resolution == 0) ||
      ((UINTN)mResolutions[0].Width * mResolutions[0].Height * 4 > Size))
  {
    return EFI_UNSUPPORTED;
  }

  SelectMode (0);

  Display.Header.Type    = ACPI_DEVICE_PATH;
  Display.Header.SubType = ACPI_ADR_DP;
  SetDevicePathNodeLength (&Display.Header, sizeof (Display));
  Display.ADR = ACPI_DISPLAY_ADR (1, 0, 0, 1, 0, ACPI_ADR_DISPLAY_TYPE_VGA, 0, 0);
  Handle      = NULL;
  Status      = gBS->InstallMultipleProtocolInterfaces (
                       &Handle,
                       &gEfiDevicePathProtocolGuid,
                       AppendDevicePathNode (DevicePathFromHandle (Handles[Index]), &Display.Header),
                       &gEfiGraphicsOutputProtocolGuid,
                       &mGop,
                       NULL
                       );
  if (EFI_ERROR (Status)) {
    return Status;
  }

  return gBS->InstallProtocolInterface (&gST->ConsoleOutHandle, &gEfiGraphicsOutputProtocolGuid, EFI_NATIVE_INTERFACE, &mGop);
}
