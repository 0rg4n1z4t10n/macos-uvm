/** @file
  From the reset vector to the DXE core, without PEI: find the RAM, describe
  it in HOBs at the top of low memory, load the DXE core there and start it.
  Runs in place from flash, so it has no writable globals.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiPei.h>
#include <Guid/MemoryAllocationHob.h>
#include <Guid/MemoryTypeInformation.h>
#include <Guid/UvmPlatform.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/IoLib.h>
#include <Library/PcdLib.h>
#include <Library/PeCoffLib.h>
#include <Library/UvmTscLib.h>
#include <UvmPorts.h>

#define CMOS_INDEX         0x70
#define CMOS_DATA          0x71
#define DXE_STACK_SIZE     SIZE_128KB
#define DXE_REGION_SIZE    SIZE_64MB
#define PHYSICAL_BITS      40
#define PCI_MMIO32_END     0xFC000000ULL

#define PAGE_TABLE_ENTRY   0x23ULL
#define PAGE_2MB_LEAF      0xE3ULL
#define PAGE_1GB_BIT       BIT7

STATIC CONST EFI_MEMORY_TYPE_INFORMATION  mMemoryTypes[] = {
  { EfiACPIMemoryNVS,       0x004 },
  { EfiACPIReclaimMemory,   0x008 },
  { EfiReservedMemoryType,  0x004 },
  { EfiRuntimeServicesData, 0x040 },
  { EfiRuntimeServicesCode, 0x030 },
  { EfiBootServicesCode,    0x180 },
  { EfiBootServicesData,    0xF00 },
  { EfiMaxMemoryType,       0x000 }
};

#define RAM_ATTRIBUTES  (EFI_RESOURCE_ATTRIBUTE_PRESENT |\
                         EFI_RESOURCE_ATTRIBUTE_INITIALIZED |\
                         EFI_RESOURCE_ATTRIBUTE_UNCACHEABLE |\
                         EFI_RESOURCE_ATTRIBUTE_WRITE_COMBINEABLE |\
                         EFI_RESOURCE_ATTRIBUTE_WRITE_THROUGH_CACHEABLE |\
                         EFI_RESOURCE_ATTRIBUTE_WRITE_BACK_CACHEABLE |\
                         EFI_RESOURCE_ATTRIBUTE_TESTED)

#define MMIO_ATTRIBUTES  (EFI_RESOURCE_ATTRIBUTE_PRESENT |\
                          EFI_RESOURCE_ATTRIBUTE_INITIALIZED |\
                          EFI_RESOURCE_ATTRIBUTE_UNCACHEABLE |\
                          EFI_RESOURCE_ATTRIBUTE_TESTED)

STATIC
UINT8
Cmos (
  IN UINT8  Index
  )
{
  IoWrite8 (CMOS_INDEX, Index);
  return IoRead8 (CMOS_DATA);
}

STATIC
VOID *
AddHob (
  IN OUT EFI_HOB_HANDOFF_INFO_TABLE  *Phit,
  IN     UINT16                      Type,
  IN     UINTN                       Length
  )
{
  EFI_HOB_GENERIC_HEADER  *Hob, *End;

  Hob            = (VOID *)(UINTN)Phit->EfiEndOfHobList;
  Hob->HobType   = Type;
  Hob->HobLength = (UINT16)ALIGN_VALUE (Length, 8);
  Hob->Reserved  = 0;
  End            = (VOID *)((UINT8 *)Hob + Hob->HobLength);
  End->HobType   = EFI_HOB_TYPE_END_OF_HOB_LIST;
  End->HobLength = sizeof (*End);
  End->Reserved  = 0;

  Phit->EfiEndOfHobList     = (UINTN)End;
  Phit->EfiFreeMemoryBottom = (UINTN)(End + 1);
  return Hob;
}

STATIC
VOID
AddResource (
  IN OUT EFI_HOB_HANDOFF_INFO_TABLE  *Phit,
  IN     EFI_RESOURCE_TYPE           Type,
  IN     UINT32                      Attributes,
  IN     UINT64                      Base,
  IN     UINT64                      End
  )
{
  EFI_HOB_RESOURCE_DESCRIPTOR  *Hob;

  if (End <= Base) {
    return;
  }

  Hob                    = AddHob (Phit, EFI_HOB_TYPE_RESOURCE_DESCRIPTOR, sizeof (*Hob));
  Hob->ResourceType      = Type;
  Hob->ResourceAttribute = Attributes;
  Hob->PhysicalStart     = Base;
  Hob->ResourceLength    = End - Base;
  ZeroMem (&Hob->Owner, sizeof (Hob->Owner));
}

STATIC
EFI_HOB_MEMORY_ALLOCATION_MODULE *
AddAllocation (
  IN OUT EFI_HOB_HANDOFF_INFO_TABLE  *Phit,
  IN     CONST EFI_GUID              *Name,
  IN     UINT64                      Base,
  IN     UINT64                      Length,
  IN     UINTN                       HobSize
  )
{
  EFI_HOB_MEMORY_ALLOCATION_MODULE  *Hob;

  Hob = AddHob (Phit, EFI_HOB_TYPE_MEMORY_ALLOCATION, HobSize);
  ZeroMem (&Hob->MemoryAllocationHeader, sizeof (Hob->MemoryAllocationHeader));
  if (Name != NULL) {
    CopyGuid (&Hob->MemoryAllocationHeader.Name, Name);
  }

  Hob->MemoryAllocationHeader.MemoryBaseAddress = Base;
  Hob->MemoryAllocationHeader.MemoryLength      = Length;
  Hob->MemoryAllocationHeader.MemoryType        = EfiBootServicesData;
  return Hob;
}

STATIC
VOID *
AddGuidHob (
  IN OUT EFI_HOB_HANDOFF_INFO_TABLE  *Phit,
  IN     CONST EFI_GUID              *Guid,
  IN     CONST VOID                  *Data,
  IN     UINTN                       Size
  )
{
  EFI_HOB_GUID_TYPE  *Hob;

  Hob = AddHob (Phit, EFI_HOB_TYPE_GUID_EXTENSION, sizeof (*Hob) + Size);
  CopyGuid (&Hob->Name, Guid);
  CopyMem (Hob + 1, Data, Size);
  return Hob + 1;
}

/**
  Map memory above 4 GB with 2 MB pages, when the reset vector could not use
  1 GB pages.

  @return The new top of free low memory: one page less per GB mapped.
**/
STATIC
UINT64
MapHighMemory (
  IN UINT64  Top,
  IN UINT64  HighMemory
  )
{
  UINT64  *Pdpt, *Pd;
  UINTN   Gigabyte, Last, Index;

  Pdpt = (UINT64 *)(UINTN)(FixedPcdGet32 (PcdUvmPageTableBase) + EFI_PAGE_SIZE);
  if ((HighMemory == 0) || ((Pdpt[0] & PAGE_1GB_BIT) != 0)) {
    return Top;
  }

  Last = MIN (4 + (UINTN)((HighMemory + SIZE_1GB - 1) / SIZE_1GB), 512);
  for (Gigabyte = 4; Gigabyte < Last; Gigabyte++) {
    Top -= EFI_PAGE_SIZE;
    Pd   = (UINT64 *)(UINTN)Top;
    for (Index = 0; Index < 512; Index++) {
      Pd[Index] = ((UINT64)Gigabyte << 30) + ((UINT64)Index << 21) + PAGE_2MB_LEAF;
    }

    Pdpt[Gigabyte] = Top + PAGE_TABLE_ENTRY;
  }

  return Top;
}

STATIC
VOID *
FindDxeCore (
  OUT EFI_GUID  *Name
  )
{
  EFI_FIRMWARE_VOLUME_HEADER  *Fv;
  EFI_FFS_FILE_HEADER         *File;
  EFI_COMMON_SECTION_HEADER   *Section;
  UINTN                       End, FileSize;

  Fv   = (VOID *)(UINTN)FixedPcdGet32 (PcdUvmDxeFvBase);
  End  = (UINTN)Fv + (UINTN)Fv->FvLength;
  File = (VOID *)((UINTN)Fv + Fv->HeaderLength);
  if (Fv->ExtHeaderOffset != 0) {
    EFI_FIRMWARE_VOLUME_EXT_HEADER  *Ext;

    Ext  = (VOID *)((UINTN)Fv + Fv->ExtHeaderOffset);
    File = (VOID *)ALIGN_VALUE ((UINTN)Ext + Ext->ExtHeaderSize, 8);
  }

  while ((UINTN)File < End) {
    FileSize = IS_FFS_FILE2 (File) ? FFS_FILE2_SIZE (File) : FFS_FILE_SIZE (File);
    if (File->Type == EFI_FV_FILETYPE_DXE_CORE) {
      Section = (VOID *)(IS_FFS_FILE2 (File) ? (UINTN)((EFI_FFS_FILE_HEADER2 *)File + 1) : (UINTN)(File + 1));
      while (Section->Type != EFI_SECTION_PE32) {
        Section = (VOID *)ALIGN_VALUE ((UINTN)Section + SECTION_SIZE (Section), 4);
      }

      CopyGuid (Name, &File->Name);
      return Section + 1;
    }

    if ((FileSize == 0) || (FileSize == 0xFFFFFF)) {
      break;
    }

    File = (VOID *)ALIGN_VALUE ((UINTN)File + FileSize, 8);
  }

  return NULL;
}

VOID
EFIAPI
SecMain (
  VOID
  )
{
  UVM_PLATFORM                       Platform;
  EFI_HOB_HANDOFF_INFO_TABLE         *Phit;
  EFI_HOB_CPU                        *Cpu;
  EFI_HOB_FIRMWARE_VOLUME            *Fv;
  EFI_HOB_MEMORY_ALLOCATION_MODULE   *Module;
  PE_COFF_LOADER_IMAGE_CONTEXT       Image;
  EFI_GUID                           Name;
  UINT64                             Top, Bottom, StackBase;
  VOID                               *DxeCore;

  UVM_MARK ('S', 'E', 'C', 'S');
  ZeroMem (&Platform, sizeof (Platform));
  Platform.HasPorts   = IoRead32 (UVM_PORT_BLK) == UVM_MAGIC;
  Platform.LowMemory  = LShiftU64 (Cmos (0x34) | (Cmos (0x35) << 8), 16) + SIZE_16MB;
  Platform.HighMemory = LShiftU64 (Cmos (0x5B) | (Cmos (0x5C) << 8) | (Cmos (0x5D) << 16), 16);
  UvmDetectFrequencies (&Platform.TscKHz, &Platform.ApicBusKHz);
  UVM_MARK ('P', 'E', 'I', 'S');

  Top    = MapHighMemory (Platform.LowMemory, Platform.HighMemory);
  Bottom = Platform.LowMemory - DXE_REGION_SIZE;

  Phit                      = (VOID *)(UINTN)Bottom;
  Phit->Header.HobType      = EFI_HOB_TYPE_HANDOFF;
  Phit->Header.HobLength    = sizeof (*Phit);
  Phit->Header.Reserved     = 0;
  Phit->Version             = EFI_HOB_HANDOFF_TABLE_VERSION;
  Phit->BootMode            = BOOT_WITH_FULL_CONFIGURATION;
  Phit->EfiMemoryTop        = Platform.LowMemory;
  Phit->EfiMemoryBottom     = Bottom;
  Phit->EfiEndOfHobList     = (UINTN)(Phit + 1);

  Cpu                    = AddHob (Phit, EFI_HOB_TYPE_CPU, sizeof (*Cpu));
  Cpu->SizeOfMemorySpace = PHYSICAL_BITS;
  Cpu->SizeOfIoSpace     = 16;
  ZeroMem (Cpu->Reserved, sizeof (Cpu->Reserved));

  AddResource (Phit, EFI_RESOURCE_SYSTEM_MEMORY, RAM_ATTRIBUTES, 0, 0xA0000);
  AddResource (Phit, EFI_RESOURCE_MEMORY_MAPPED_IO, MMIO_ATTRIBUTES, 0xA0000, BASE_1MB);
  AddResource (Phit, EFI_RESOURCE_SYSTEM_MEMORY, RAM_ATTRIBUTES, BASE_1MB, Platform.LowMemory);
  AddResource (Phit, EFI_RESOURCE_MEMORY_MAPPED_IO, MMIO_ATTRIBUTES, MAX (Platform.LowMemory, BASE_2GB), PCI_MMIO32_END);
  AddResource (Phit, EFI_RESOURCE_MEMORY_MAPPED_IO, MMIO_ATTRIBUTES, 0xFEC00000, 0xFEC01000);
  AddResource (Phit, EFI_RESOURCE_MEMORY_MAPPED_IO, MMIO_ATTRIBUTES, 0xFED00000, 0xFED00400);
  AddResource (Phit, EFI_RESOURCE_MEMORY_MAPPED_IO, MMIO_ATTRIBUTES, 0xFEE00000, 0xFEF00000);
  AddResource (Phit, EFI_RESOURCE_SYSTEM_MEMORY, RAM_ATTRIBUTES, BASE_4GB, BASE_4GB + Platform.HighMemory);

  AddGuidHob (Phit, &gUvmPlatformHobGuid, &Platform, sizeof (Platform));
  AddGuidHob (Phit, &gEfiMemoryTypeInformationGuid, mMemoryTypes, sizeof (mMemoryTypes));

  Fv              = AddHob (Phit, EFI_HOB_TYPE_FV, sizeof (*Fv));
  Fv->BaseAddress = FixedPcdGet32 (PcdUvmDxeFvBase);
  Fv->Length      = FixedPcdGet32 (PcdUvmDxeFvSize);

  AddAllocation (Phit, NULL, FixedPcdGet32 (PcdUvmPageTableBase), FixedPcdGet32 (PcdUvmPageTableSize), sizeof (EFI_HOB_MEMORY_ALLOCATION));
  if (Top != Platform.LowMemory) {
    AddAllocation (Phit, NULL, Top, Platform.LowMemory - Top, sizeof (EFI_HOB_MEMORY_ALLOCATION));
  }

  StackBase = Top - DXE_STACK_SIZE;
  AddAllocation (Phit, &gEfiHobMemoryAllocStackGuid, StackBase, DXE_STACK_SIZE, sizeof (EFI_HOB_MEMORY_ALLOCATION_STACK));

  DxeCore = FindDxeCore (&Name);
  ZeroMem (&Image, sizeof (Image));
  Image.Handle    = DxeCore;
  Image.ImageRead = PeCoffLoaderImageReadFromMemory;
  if ((DxeCore == NULL) || RETURN_ERROR (PeCoffLoaderGetImageInfo (&Image))) {
    CpuDeadLoop ();
  }

  Image.ImageAddress = (StackBase - ALIGN_VALUE (Image.ImageSize, EFI_PAGE_SIZE)) & ~(UINT64)EFI_PAGE_MASK;
  if (RETURN_ERROR (PeCoffLoaderLoadImage (&Image)) || RETURN_ERROR (PeCoffLoaderRelocateImage (&Image))) {
    CpuDeadLoop ();
  }

  Module = AddAllocation (Phit, &gEfiHobMemoryAllocModuleGuid, Image.ImageAddress, StackBase - Image.ImageAddress, sizeof (*Module));
  Module->MemoryAllocationHeader.MemoryType = EfiBootServicesCode;
  CopyGuid (&Module->ModuleName, &Name);
  Module->EntryPoint = Image.EntryPoint;

  Phit->EfiFreeMemoryTop    = Image.ImageAddress;
  Phit->EfiFreeMemoryBottom = ALIGN_VALUE (Phit->EfiFreeMemoryBottom, EFI_PAGE_SIZE);

  UVM_MARK ('D', 'X', 'E', 'S');
  SwitchStack ((SWITCH_STACK_ENTRY_POINT)(UINTN)Image.EntryPoint, Phit, NULL, (VOID *)(UINTN)(Top - 32));
  CpuDeadLoop ();
}
