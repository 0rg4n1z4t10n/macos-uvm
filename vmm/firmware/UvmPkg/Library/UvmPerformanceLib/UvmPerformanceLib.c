/** @file
  PerformanceLib for the DXE core that marks the start (DRVS) and end (DRVE)
  of every image on the VMM's timeline, with the first 32 bits of its file
  GUID as the value (0 for images that don't come from a firmware volume).
  fwmarks.py turns the marks into a table.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/ExtendedFirmwarePerformance.h>
#include <Library/PerformanceLib.h>
#include <Protocol/FirmwareVolume2.h>
#include <Protocol/LoadedImage.h>
#include <UvmPorts.h>

EFI_STATUS
EFIAPI
CoreHandleProtocol (
  IN  EFI_HANDLE  UserHandle,
  IN  EFI_GUID    *Protocol,
  OUT VOID        **Interface
  );

STATIC
UINT32
ImageId (
  IN EFI_HANDLE  Image
  )
{
  EFI_LOADED_IMAGE_PROTOCOL          *Loaded;
  MEDIA_FW_VOL_FILEPATH_DEVICE_PATH  *Path;

  if (EFI_ERROR (CoreHandleProtocol (Image, &gEfiLoadedImageProtocolGuid, (VOID **)&Loaded)) || (Loaded->FilePath == NULL)) {
    return 0;
  }

  Path = (VOID *)Loaded->FilePath;
  if ((Path->Header.Type != MEDIA_DEVICE_PATH) || (Path->Header.SubType != MEDIA_PIWG_FW_FILE_DP)) {
    return 0;
  }

  return Path->FvFileName.Data1;
}

RETURN_STATUS
EFIAPI
LogPerformanceMeasurement (
  IN CONST VOID   *CallerIdentifier OPTIONAL,
  IN CONST VOID   *Guid     OPTIONAL,
  IN CONST CHAR8  *String   OPTIONAL,
  IN UINT64       Address  OPTIONAL,
  IN UINT32       Identifier
  )
{
  if ((Identifier == MODULE_START_ID) || (Identifier == MODULE_END_ID)) {
    IoWrite32 (UVM_PORT_MARK_VALUE, ImageId ((EFI_HANDLE)CallerIdentifier));
    IoWrite32 (UVM_PORT_MARK, (Identifier == MODULE_START_ID) ? SIGNATURE_32 ('D', 'R', 'V', 'S') : SIGNATURE_32 ('D', 'R', 'V', 'E'));
  }

  return RETURN_SUCCESS;
}

BOOLEAN
EFIAPI
LogPerformanceMeasurementEnabled (
  IN CONST UINTN  Type
  )
{
  return Type == PERF_CORE_START_IMAGE;
}

BOOLEAN
EFIAPI
PerformanceMeasurementEnabled (
  VOID
  )
{
  return FALSE;
}

RETURN_STATUS
EFIAPI
StartPerformanceMeasurement (
  IN CONST VOID   *Handle   OPTIONAL,
  IN CONST CHAR8  *Token    OPTIONAL,
  IN CONST CHAR8  *Module   OPTIONAL,
  IN UINT64       TimeStamp
  )
{
  return RETURN_UNSUPPORTED;
}

RETURN_STATUS
EFIAPI
EndPerformanceMeasurement (
  IN CONST VOID   *Handle   OPTIONAL,
  IN CONST CHAR8  *Token    OPTIONAL,
  IN CONST CHAR8  *Module   OPTIONAL,
  IN UINT64       TimeStamp
  )
{
  return RETURN_UNSUPPORTED;
}

UINTN
EFIAPI
GetPerformanceMeasurement (
  IN  UINTN        LogEntryKey,
  OUT CONST VOID   **Handle,
  OUT CONST CHAR8  **Token,
  OUT CONST CHAR8  **Module,
  OUT UINT64       *StartTimeStamp,
  OUT UINT64       *EndTimeStamp
  )
{
  return 0;
}

RETURN_STATUS
EFIAPI
StartPerformanceMeasurementEx (
  IN CONST VOID   *Handle   OPTIONAL,
  IN CONST CHAR8  *Token    OPTIONAL,
  IN CONST CHAR8  *Module   OPTIONAL,
  IN UINT64       TimeStamp,
  IN UINT32       Identifier
  )
{
  return RETURN_UNSUPPORTED;
}

RETURN_STATUS
EFIAPI
EndPerformanceMeasurementEx (
  IN CONST VOID   *Handle   OPTIONAL,
  IN CONST CHAR8  *Token    OPTIONAL,
  IN CONST CHAR8  *Module   OPTIONAL,
  IN UINT64       TimeStamp,
  IN UINT32       Identifier
  )
{
  return RETURN_UNSUPPORTED;
}

UINTN
EFIAPI
GetPerformanceMeasurementEx (
  IN  UINTN        LogEntryKey,
  OUT CONST VOID   **Handle,
  OUT CONST CHAR8  **Token,
  OUT CONST CHAR8  **Module,
  OUT UINT64       *StartTimeStamp,
  OUT UINT64       *EndTimeStamp,
  OUT UINT32       *Identifier
  )
{
  return 0;
}
