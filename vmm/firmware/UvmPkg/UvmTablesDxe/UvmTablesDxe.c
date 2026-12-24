/** @file
  Hands the VMM's ACPI and SMBIOS tables to the operating system.

  The VMM leaves them, finished, in the legacy BIOS area. That range is not
  part of the UEFI memory map, so they are copied to memory that is, and the
  addresses and checksums in the copies are updated.

  SPDX-License-Identifier: BSD-2-Clause-Patent
**/
#include <PiDxe.h>
#include <Guid/Acpi.h>
#include <Guid/SmBios.h>
#include <IndustryStandard/Acpi.h>
#include <IndustryStandard/SmBios.h>
#include <Library/BaseLib.h>
#include <Library/BaseMemoryLib.h>
#include <Library/UefiBootServicesTableLib.h>

#define VMM_ACPI_BASE    0xF2400
#define VMM_SMBIOS_BASE  0xF1000
#define LEGACY_AREA      0xE0000
#define TABLE_ALIGNMENT  64
#define MAX_TABLES       32

typedef EFI_ACPI_2_0_ROOT_SYSTEM_DESCRIPTION_POINTER  RSDP;
typedef EFI_ACPI_2_0_FIXED_ACPI_DESCRIPTION_TABLE     FADT;
typedef EFI_ACPI_DESCRIPTION_HEADER                   HEADER;

STATIC UINT8  *mNext;

STATIC
VOID *
FindInLegacyArea (
  IN CONST CHAR8  *Anchor,
  IN UINTN        Length,
  IN UINTN        Expected
  )
{
  UINTN  Address;

  if (CompareMem ((VOID *)Expected, Anchor, Length) == 0) {
    return (VOID *)Expected;
  }

  for (Address = LEGACY_AREA; Address < BASE_1MB; Address += 16) {
    if (CompareMem ((VOID *)Address, Anchor, Length) == 0) {
      return (VOID *)Address;
    }
  }

  return NULL;
}

STATIC
VOID *
Place (
  IN CONST VOID  *Table,
  IN UINTN       Length
  )
{
  VOID  *Copy;

  Copy = mNext;
  CopyMem (Copy, Table, Length);
  mNext += ALIGN_VALUE (Length, TABLE_ALIGNMENT);
  return Copy;
}

STATIC
VOID
UpdateChecksum (
  IN OUT VOID   *Table,
  IN     UINTN  Length,
  IN OUT UINT8  *Checksum
  )
{
  *Checksum = 0;
  *Checksum = CalculateCheckSum8 (Table, Length);
}

STATIC
EFI_STATUS
InstallAcpi (
  VOID
  )
{
  RSDP                                          *Rsdp;
  HEADER                                        *Xsdt, *Rsdt, *Table[MAX_TABLES];
  FADT                                          *Fadt;
  HEADER                                        *Dsdt;
  EFI_ACPI_2_0_FIRMWARE_ACPI_CONTROL_STRUCTURE  *Facs;
  UINTN                                         Count, Index, Size;
  EFI_PHYSICAL_ADDRESS                          Memory, NvsMemory;
  EFI_STATUS                                    Status;

  Rsdp = FindInLegacyArea ("RSD PTR ", 8, VMM_ACPI_BASE);
  if ((Rsdp == NULL) || (Rsdp->Revision < 2) || (Rsdp->XsdtAddress == 0)) {
    return EFI_NOT_FOUND;
  }

  Xsdt  = (HEADER *)(UINTN)Rsdp->XsdtAddress;
  Count = (Xsdt->Length - sizeof (*Xsdt)) / sizeof (UINT64);
  Count = MIN (Count, MAX_TABLES);
  Dsdt  = NULL;
  Facs  = NULL;
  Size  = ALIGN_VALUE (sizeof (*Rsdp), TABLE_ALIGNMENT) + 2 * ALIGN_VALUE (Xsdt->Length, TABLE_ALIGNMENT);
  for (Index = 0; Index < Count; Index++) {
    Table[Index] = (HEADER *)(UINTN)ReadUnaligned64 ((UINT64 *)(Xsdt + 1) + Index);
    Size        += ALIGN_VALUE (Table[Index]->Length, TABLE_ALIGNMENT);
    if (Table[Index]->Signature == EFI_ACPI_2_0_FIXED_ACPI_DESCRIPTION_TABLE_SIGNATURE) {
      Fadt  = (FADT *)Table[Index];
      Dsdt  = (HEADER *)(UINTN)((Fadt->XDsdt != 0) ? Fadt->XDsdt : Fadt->Dsdt);
      Facs  = (VOID *)(UINTN)((Fadt->XFirmwareCtrl != 0) ? Fadt->XFirmwareCtrl : Fadt->FirmwareCtrl);
      Size += ALIGN_VALUE (Dsdt->Length, TABLE_ALIGNMENT);
    }
  }

  Memory = MAX_UINT32;
  Status = gBS->AllocatePages (AllocateMaxAddress, EfiACPIReclaimMemory, EFI_SIZE_TO_PAGES (Size), &Memory);
  if (EFI_ERROR (Status)) {
    return Status;
  }

  if (Facs != NULL) {
    NvsMemory = MAX_UINT32;
    Status    = gBS->AllocatePages (AllocateMaxAddress, EfiACPIMemoryNVS, 1, &NvsMemory);
    if (EFI_ERROR (Status)) {
      return Status;
    }

    Facs = CopyMem ((VOID *)(UINTN)NvsMemory, Facs, Facs->Length);
  }

  mNext        = (UINT8 *)(UINTN)Memory;
  Rsdp         = Place (Rsdp, sizeof (*Rsdp));
  Rsdt         = Place (Xsdt, sizeof (*Xsdt) + Count * sizeof (UINT64));
  Xsdt         = Place (Xsdt, sizeof (*Xsdt) + Count * sizeof (UINT64));
  Rsdt->Signature = EFI_ACPI_2_0_ROOT_SYSTEM_DESCRIPTION_TABLE_SIGNATURE;
  Rsdt->Length    = (UINT32)(sizeof (*Rsdt) + Count * sizeof (UINT32));
  Xsdt->Length    = (UINT32)(sizeof (*Xsdt) + Count * sizeof (UINT64));

  for (Index = 0; Index < Count; Index++) {
    Table[Index] = Place (Table[Index], Table[Index]->Length);
    UpdateChecksum (Table[Index], Table[Index]->Length, &Table[Index]->Checksum);
    if (Table[Index]->Signature == EFI_ACPI_2_0_FIXED_ACPI_DESCRIPTION_TABLE_SIGNATURE) {
      Fadt                = (FADT *)Table[Index];
      Dsdt                = Place (Dsdt, Dsdt->Length);
      UpdateChecksum (Dsdt, Dsdt->Length, &Dsdt->Checksum);
      Fadt->Dsdt          = (UINT32)(UINTN)Dsdt;
      Fadt->XDsdt         = (UINTN)Dsdt;
      Fadt->FirmwareCtrl  = (UINT32)(UINTN)Facs;
      Fadt->XFirmwareCtrl = (UINTN)Facs;
      UpdateChecksum (Fadt, Fadt->Header.Length, &Fadt->Header.Checksum);
    }

    ((UINT32 *)(Rsdt + 1))[Index] = (UINT32)(UINTN)Table[Index];
    WriteUnaligned64 ((UINT64 *)(Xsdt + 1) + Index, (UINTN)Table[Index]);
  }

  UpdateChecksum (Rsdt, Rsdt->Length, &Rsdt->Checksum);
  UpdateChecksum (Xsdt, Xsdt->Length, &Xsdt->Checksum);
  Rsdp->RsdtAddress = (UINT32)(UINTN)Rsdt;
  Rsdp->XsdtAddress = (UINTN)Xsdt;
  UpdateChecksum (Rsdp, 20, &Rsdp->Checksum);
  UpdateChecksum (Rsdp, sizeof (*Rsdp), &Rsdp->ExtendedChecksum);

  gBS->InstallConfigurationTable (&gEfiAcpi20TableGuid, Rsdp);
  return gBS->InstallConfigurationTable (&gEfiAcpi10TableGuid, Rsdp);
}

STATIC
EFI_STATUS
InstallSmbios (
  VOID
  )
{
  SMBIOS_TABLE_ENTRY_POINT  *Entry;
  EFI_PHYSICAL_ADDRESS      Memory;
  VOID                      *Structures;
  EFI_STATUS                Status;

  Entry = FindInLegacyArea ("_SM_", 4, VMM_SMBIOS_BASE);
  if (Entry == NULL) {
    return EFI_NOT_FOUND;
  }

  Memory = MAX_UINT32;
  Status = gBS->AllocatePages (
                  AllocateMaxAddress,
                  EfiRuntimeServicesData,
                  EFI_SIZE_TO_PAGES (ALIGN_VALUE (Entry->EntryPointLength, TABLE_ALIGNMENT) + Entry->TableLength),
                  &Memory
                  );
  if (EFI_ERROR (Status)) {
    return Status;
  }

  mNext               = (UINT8 *)(UINTN)Memory;
  Entry               = Place (Entry, Entry->EntryPointLength);
  Structures          = Place ((VOID *)(UINTN)Entry->TableAddress, Entry->TableLength);
  Entry->TableAddress = (UINT32)(UINTN)Structures;
  UpdateChecksum ((UINT8 *)Entry + 0x10, 0x0F, &Entry->IntermediateChecksum);
  UpdateChecksum (Entry, Entry->EntryPointLength, &Entry->EntryPointStructureChecksum);
  return gBS->InstallConfigurationTable (&gEfiSmbiosTableGuid, Entry);
}

EFI_STATUS
EFIAPI
UvmTablesEntry (
  IN EFI_HANDLE        ImageHandle,
  IN EFI_SYSTEM_TABLE  *SystemTable
  )
{
  InstallAcpi ();
  InstallSmbios ();
  return EFI_ABORTED;
}
