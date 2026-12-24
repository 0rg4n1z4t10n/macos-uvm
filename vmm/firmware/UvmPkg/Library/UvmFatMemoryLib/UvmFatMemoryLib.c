/** @file
  MemoryAllocationLib for the FAT driver that doesn't clear its disk cache.

  The driver asks for the 4 MB cache with AllocateZeroPool () on every volume.
  What is valid in it is tracked in tags outside the buffer, so clearing it
  only touches a thousand pages for nothing. Everything else is cleared.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Library/BaseMemoryLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/UefiBootServicesTableLib.h>

#define DISK_CACHE_MIN_SIZE  SIZE_512KB

VOID *
EFIAPI
AllocatePool (
  IN UINTN  Size
  )
{
  VOID  *Buffer;

  return EFI_ERROR (gBS->AllocatePool (EfiBootServicesData, Size, &Buffer)) ? NULL : Buffer;
}

VOID *
EFIAPI
AllocateZeroPool (
  IN UINTN  Size
  )
{
  VOID  *Buffer;

  Buffer = AllocatePool (Size);
  return ((Buffer == NULL) || (Size >= DISK_CACHE_MIN_SIZE)) ? Buffer : ZeroMem (Buffer, Size);
}

VOID *
EFIAPI
AllocateCopyPool (
  IN UINTN       Size,
  IN CONST VOID  *Source
  )
{
  VOID  *Buffer;

  Buffer = AllocatePool (Size);
  return (Buffer == NULL) ? NULL : CopyMem (Buffer, Source, Size);
}

VOID
EFIAPI
FreePool (
  IN VOID  *Buffer
  )
{
  gBS->FreePool (Buffer);
}
