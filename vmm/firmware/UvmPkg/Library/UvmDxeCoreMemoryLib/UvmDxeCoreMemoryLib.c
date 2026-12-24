/** @file
  MemoryAllocationLib for the DXE core that doesn't copy what is in flash.

  The DXE core caches each file of a memory mapped firmware volume in a pool
  buffer from AllocateCopyPool () and only ever reads it, so for a source in
  our flash image the source itself will do. Otherwise the whole volume would
  end up in RAM a second time.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Library/BaseMemoryLib.h>
#include <Library/MemoryAllocationLib.h>
#include <Library/PcdLib.h>

EFI_STATUS
EFIAPI
CoreAllocatePages (
  IN EFI_ALLOCATE_TYPE         Type,
  IN EFI_MEMORY_TYPE           MemoryType,
  IN UINTN                     NumberOfPages,
  IN OUT EFI_PHYSICAL_ADDRESS  *Memory
  );

EFI_STATUS
EFIAPI
CoreFreePages (
  IN EFI_PHYSICAL_ADDRESS  Memory,
  IN UINTN                 NumberOfPages
  );

EFI_STATUS
EFIAPI
CoreAllocatePool (
  IN  EFI_MEMORY_TYPE  PoolType,
  IN  UINTN            Size,
  OUT VOID             **Buffer
  );

EFI_STATUS
EFIAPI
CoreFreePool (
  IN VOID  *Buffer
  );

STATIC
BOOLEAN
InFlash (
  IN CONST VOID  *Buffer
  )
{
  return ((UINTN)Buffer >= FixedPcdGet32 (PcdUvmFallbackFvBase)) && ((UINTN)Buffer < BASE_4GB);
}

STATIC
VOID *
Pool (
  IN EFI_MEMORY_TYPE  Type,
  IN UINTN            Size
  )
{
  VOID  *Buffer;

  return EFI_ERROR (CoreAllocatePool (Type, Size, &Buffer)) ? NULL : Buffer;
}

STATIC
VOID *
Pages (
  IN EFI_MEMORY_TYPE  Type,
  IN UINTN            Count
  )
{
  EFI_PHYSICAL_ADDRESS  Memory;

  if ((Count == 0) || EFI_ERROR (CoreAllocatePages (AllocateAnyPages, Type, Count, &Memory))) {
    return NULL;
  }

  return (VOID *)(UINTN)Memory;
}

VOID *
EFIAPI
AllocatePages (
  IN UINTN  Count
  )
{
  return Pages (EfiBootServicesData, Count);
}

VOID
EFIAPI
FreePages (
  IN VOID   *Buffer,
  IN UINTN  Count
  )
{
  CoreFreePages ((UINTN)Buffer, Count);
}

VOID *
EFIAPI
AllocateAlignedPages (
  IN UINTN  Count,
  IN UINTN  Alignment
  )
{
  UINTN  Memory, Aligned, Extra;

  if (Alignment <= EFI_PAGE_SIZE) {
    return AllocatePages (Count);
  }

  Extra  = EFI_SIZE_TO_PAGES (Alignment);
  Memory = (UINTN)AllocatePages (Count + Extra);
  if (Memory == 0) {
    return NULL;
  }

  Aligned = ALIGN_VALUE (Memory, Alignment);
  if (Aligned != Memory) {
    FreePages ((VOID *)Memory, EFI_SIZE_TO_PAGES (Aligned - Memory));
  }

  Extra -= EFI_SIZE_TO_PAGES (Aligned - Memory);
  if (Extra != 0) {
    FreePages ((VOID *)(Aligned + EFI_PAGES_TO_SIZE (Count)), Extra);
  }

  return (VOID *)Aligned;
}

VOID
EFIAPI
FreeAlignedPages (
  IN VOID   *Buffer,
  IN UINTN  Count
  )
{
  FreePages (Buffer, Count);
}

VOID *
EFIAPI
AllocatePool (
  IN UINTN  Size
  )
{
  return Pool (EfiBootServicesData, Size);
}

VOID *
EFIAPI
AllocateRuntimePool (
  IN UINTN  Size
  )
{
  return Pool (EfiRuntimeServicesData, Size);
}

VOID *
EFIAPI
AllocateZeroPool (
  IN UINTN  Size
  )
{
  VOID  *Buffer;

  Buffer = AllocatePool (Size);
  return (Buffer == NULL) ? NULL : ZeroMem (Buffer, Size);
}

VOID *
EFIAPI
AllocateRuntimeZeroPool (
  IN UINTN  Size
  )
{
  VOID  *Buffer;

  Buffer = AllocateRuntimePool (Size);
  return (Buffer == NULL) ? NULL : ZeroMem (Buffer, Size);
}

VOID *
EFIAPI
AllocateCopyPool (
  IN UINTN       Size,
  IN CONST VOID  *Source
  )
{
  VOID  *Buffer;

  if (InFlash (Source)) {
    return (VOID *)Source;
  }

  Buffer = AllocatePool (Size);
  return (Buffer == NULL) ? NULL : CopyMem (Buffer, Source, Size);
}

VOID *
EFIAPI
AllocateRuntimeCopyPool (
  IN UINTN       Size,
  IN CONST VOID  *Source
  )
{
  VOID  *Buffer;

  Buffer = AllocateRuntimePool (Size);
  return (Buffer == NULL) ? NULL : CopyMem (Buffer, Source, Size);
}

VOID *
EFIAPI
ReallocatePool (
  IN UINTN  OldSize,
  IN UINTN  NewSize,
  IN VOID   *OldBuffer OPTIONAL
  )
{
  VOID  *Buffer;

  Buffer = AllocateZeroPool (NewSize);
  if ((Buffer != NULL) && (OldBuffer != NULL)) {
    CopyMem (Buffer, OldBuffer, MIN (OldSize, NewSize));
    FreePool (OldBuffer);
  }

  return Buffer;
}

VOID
EFIAPI
FreePool (
  IN VOID  *Buffer
  )
{
  if (!InFlash (Buffer)) {
    CoreFreePool (Buffer);
  }
}
